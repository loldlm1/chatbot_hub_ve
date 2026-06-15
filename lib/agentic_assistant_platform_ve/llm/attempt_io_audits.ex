defmodule AgenticAssistantPlatformVe.LLM.AttemptIOAudits do
  @moduledoc """
  Stores seven-day sanitized provider request/response structural projections for
  LLM attempts.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.AttemptIOAudit
  alias AgenticAssistantPlatformVe.LLM.AttemptIOSanitizer
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @request_replace_fields [
    :workflow_phase,
    :provider,
    :model,
    :attempt_status,
    :request_json_redacted,
    :request_sha256,
    :request_bytes,
    :metadata,
    :expires_at,
    :updated_at
  ]

  @doc """
  Captures the provider request structure that is about to be sent.
  """
  def capture_request(scope, attempt, request_body, attrs \\ %{})

  def capture_request(%Scope{} = scope, %Attempt{} = attempt, request_body, attrs) do
    with :ok <- ensure_attempt_tenant(scope, attempt) do
      sanitized = AttemptIOSanitizer.sanitize(request_body, kind: :request)

      attrs =
        scope
        |> base_attrs(attempt, attrs)
        |> Map.merge(%{
          request_json_redacted: sanitized.payload,
          request_sha256: sanitized.sha256,
          request_bytes: sanitized.bytes,
          metadata: request_metadata(attrs, sanitized)
        })

      %AttemptIOAudit{}
      |> AttemptIOAudit.create_changeset(attrs)
      |> Repo.insert(
        on_conflict: {:replace, @request_replace_fields},
        conflict_target: :llm_attempt_id
      )
    end
  end

  def capture_request(_scope, _attempt, _request_body, _attrs), do: {:ok, nil}

  @doc """
  Captures a provider success structure. The attempt can still fail later if the
  platform cannot normalize or validate the response.
  """
  def capture_response(scope, attempt, response_body, attrs \\ %{})

  def capture_response(%Scope{} = scope, %Attempt{} = attempt, response_body, attrs) do
    with :ok <- ensure_attempt_tenant(scope, attempt) do
      sanitized = AttemptIOSanitizer.sanitize(response_body, kind: :response)

      attrs =
        attrs
        |> response_attrs(response_body, sanitized)
        |> Map.put(:attempt_status, attrs[:attempt_status] || "provider_response_received")

      upsert_payload(scope, attempt, attrs)
    end
  end

  def capture_response(_scope, _attempt, _response_body, _attrs), do: {:ok, nil}

  @doc """
  Captures a provider HTTP/transport/error structure.
  """
  def capture_error(scope, attempt, error_body, attrs \\ %{})

  def capture_error(%Scope{} = scope, %Attempt{} = attempt, error_body, attrs) do
    with :ok <- ensure_attempt_tenant(scope, attempt) do
      sanitized = AttemptIOSanitizer.sanitize(error_body, kind: :error)

      attrs =
        attrs
        |> error_attrs(error_body, sanitized)
        |> Map.put(:attempt_status, attrs[:attempt_status] || "provider_error_received")

      upsert_payload(scope, attempt, attrs)
    end
  end

  def capture_error(_scope, _attempt, _error_body, _attrs), do: {:ok, nil}

  @doc """
  Updates terminal attempt state and accounting after the attempt row is updated.
  """
  def update_attempt_outcome(%Scope{} = scope, %Attempt{} = attempt) do
    with :ok <- ensure_attempt_tenant(scope, attempt) do
      attrs = outcome_attrs(attempt)

      AttemptIOAudit
      |> where([audit], audit.tenant_id == ^scope.tenant_id)
      |> where([audit], audit.llm_attempt_id == ^attempt.id)
      |> Repo.one()
      |> case do
        %AttemptIOAudit{} = audit ->
          audit
          |> AttemptIOAudit.update_changeset(attrs)
          |> Repo.update()

        nil ->
          {:ok, nil}
      end
    end
  end

  def update_attempt_outcome(_scope, _attempt), do: {:ok, nil}

  def get_for_attempt(%Scope{} = scope, attempt_id) when is_integer(attempt_id) do
    AttemptIOAudit
    |> where([audit], audit.tenant_id == ^scope.tenant_id)
    |> where([audit], audit.llm_attempt_id == ^attempt_id)
    |> Repo.one()
    |> case do
      %AttemptIOAudit{} = audit -> {:ok, safe_audit(audit)}
      nil -> {:error, :not_found}
    end
  end

  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      AttemptIOAudit
      |> where([audit], audit.tenant_id == ^scope.tenant_id)
      |> where([audit], audit.llm_attempt_id in ^ids)
      |> order_by([audit], asc: audit.llm_attempt_id, asc: audit.id)
      |> Repo.all()
      |> Enum.map(&safe_audit/1)
    end
  end

  def prune_expired(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    query =
      AttemptIOAudit
      |> where([audit], audit.expires_at <= ^cutoff)
      |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp upsert_payload(%Scope{} = scope, %Attempt{} = attempt, attrs) do
    base = base_attrs(scope, attempt, attrs)
    attrs = Map.merge(base, attrs)

    %AttemptIOAudit{}
    |> AttemptIOAudit.create_changeset(attrs)
    |> Repo.insert(
      on_conflict:
        {:replace_all_except,
         [
           :id,
           :tenant_id,
           :chat_session_id,
           :user_message_id,
           :llm_attempt_id,
           :request_json_redacted,
           :request_sha256,
           :request_bytes,
           :inserted_at
         ]},
      conflict_target: :llm_attempt_id
    )
  end

  defp base_attrs(%Scope{} = scope, %Attempt{} = attempt, attrs) do
    metadata = attempt.metadata || %{}

    %{
      tenant_id: scope.tenant_id,
      chat_session_id: attempt.chat_session_id,
      user_message_id: attempt.user_message_id,
      llm_attempt_id: attempt.id,
      workflow_phase: safe_string(metadata["workflow_phase"] || "unknown", 80),
      provider: safe_string(attrs[:provider] || attempt.provider || "unknown", 80),
      model: safe_string(attrs[:model] || attempt.model || "unknown", 160),
      attempt_status: safe_string(attrs[:attempt_status] || attempt.status || "started", 80),
      request_json_redacted: %{},
      response_json_redacted: %{},
      error_json_redacted: %{},
      metadata: %{},
      retention_policy: "seven_days",
      expires_at: expires_at()
    }
  end

  defp request_metadata(attrs, sanitized) do
    %{}
    |> maybe_put("capture_stage", "request")
    |> maybe_put("request_truncated", sanitized.truncated?)
    |> maybe_put("provider_http_status", attrs[:provider_http_status])
  end

  defp response_attrs(attrs, response_body, sanitized) do
    response_provider_attrs(response_body)
    |> Map.merge(%{
      response_json_redacted: sanitized.payload,
      response_sha256: sanitized.sha256,
      response_bytes: sanitized.bytes,
      metadata: %{
        "capture_stage" => "response",
        "response_truncated" => sanitized.truncated?
      }
    })
    |> maybe_put(:provider_http_status, attrs[:provider_http_status])
  end

  defp error_attrs(attrs, error_body, sanitized) do
    response_provider_attrs(error_body)
    |> Map.merge(%{
      error_json_redacted: sanitized.payload,
      response_sha256: sanitized.sha256,
      response_bytes: sanitized.bytes,
      metadata: %{
        "capture_stage" => "error",
        "response_truncated" => sanitized.truncated?
      }
    })
    |> maybe_put(:provider_http_status, attrs[:provider_http_status])
    |> maybe_put(:failure_category, attrs[:failure_category])
  end

  defp response_provider_attrs(%{} = body) do
    first_provider = first_openrouter_provider(body)

    %{}
    |> maybe_put(:provider_body_id, body["id"])
    |> maybe_put(:provider_generation_id, body["generation_id"] || body["request_id"])
    |> maybe_put(:finish_reason, get_in(body, ["choices", Access.at(0), "finish_reason"]))
    |> maybe_put(:openrouter_provider_name, first_provider["provider_name"])
    |> maybe_put(:openrouter_endpoint_id, first_provider["endpoint_id"] || first_provider["id"])
    |> maybe_put(:openrouter_model_permaslug, first_provider["model_permaslug"])
    |> maybe_put(:openrouter_status, status_integer(first_provider["status"]))
  end

  defp response_provider_attrs(_body), do: %{}

  defp outcome_attrs(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}
    openrouter_provider = first_attempt_openrouter_provider(metadata)
    correlation = metadata["provider_correlation"] || %{}

    %{}
    |> maybe_put(:attempt_status, attempt.status)
    |> maybe_put(:workflow_phase, metadata["workflow_phase"])
    |> maybe_put(:provider, attempt.provider)
    |> maybe_put(:model, attempt.model)
    |> maybe_put(:provider_http_status, correlation["http_status"])
    |> maybe_put(
      :provider_generation_id,
      correlation["generation_id"] || metadata["generation_id"]
    )
    |> maybe_put(:provider_body_id, correlation["body_id"] || metadata["id"])
    |> maybe_put(:finish_reason, metadata["finish_reason"])
    |> maybe_put(:contract_failure, metadata["contract_failure"])
    |> maybe_put(:failure_category, metadata["failure_category"])
    |> maybe_put(:openrouter_provider_name, openrouter_provider["provider_name"])
    |> maybe_put(:openrouter_endpoint_id, openrouter_provider["endpoint_id"])
    |> maybe_put(:openrouter_model_permaslug, openrouter_provider["model_permaslug"])
    |> maybe_put(:openrouter_status, status_integer(openrouter_provider["status"]))
    |> maybe_put(:latency_ms, attempt.latency_ms)
    |> maybe_put(:input_tokens, attempt.input_tokens)
    |> maybe_put(:output_tokens, attempt.output_tokens)
    |> maybe_put(:estimated_cost_micros, attempt.estimated_cost_micros)
  end

  defp safe_audit(%AttemptIOAudit{} = audit) do
    %{
      id: audit.id,
      llm_attempt_id: audit.llm_attempt_id,
      workflow_phase: audit.workflow_phase,
      provider: audit.provider,
      model: audit.model,
      attempt_status: audit.attempt_status,
      request_json_redacted: audit.request_json_redacted || %{},
      response_json_redacted: audit.response_json_redacted || %{},
      error_json_redacted: audit.error_json_redacted || %{},
      request_sha256: audit.request_sha256,
      response_sha256: audit.response_sha256,
      request_bytes: audit.request_bytes,
      response_bytes: audit.response_bytes,
      openrouter_provider_name: audit.openrouter_provider_name,
      openrouter_endpoint_id: audit.openrouter_endpoint_id,
      openrouter_model_permaslug: audit.openrouter_model_permaslug,
      openrouter_status: audit.openrouter_status,
      provider_generation_id: audit.provider_generation_id,
      provider_body_id: audit.provider_body_id,
      provider_http_status: audit.provider_http_status,
      finish_reason: audit.finish_reason,
      contract_failure: audit.contract_failure,
      failure_category: audit.failure_category,
      latency_ms: audit.latency_ms,
      input_tokens: audit.input_tokens,
      output_tokens: audit.output_tokens,
      estimated_cost_micros: audit.estimated_cost_micros,
      retention_policy: audit.retention_policy,
      metadata: audit.metadata || %{},
      expires_at: audit.expires_at,
      inserted_at: audit.inserted_at,
      updated_at: audit.updated_at
    }
  end

  defp first_openrouter_provider(%{"provider_responses" => providers}) when is_list(providers) do
    providers
    |> Enum.find(%{}, fn
      %{"status" => status} when is_integer(status) and status >= 200 and status < 300 -> true
      _other -> false
    end)
    |> case do
      provider when provider != %{} -> provider
      _empty -> selected_openrouter_provider(%{"provider_responses" => providers})
    end
  end

  defp first_openrouter_provider(%{} = body), do: selected_openrouter_provider(body)

  defp selected_openrouter_provider(%{} = body) do
    selected =
      body
      |> get_in(["openrouter_metadata", "endpoints", "available"])
      |> selected_endpoint()

    provider_name = body["provider"] || selected["provider"]
    model = selected["model"] || body["model"]

    if is_binary(provider_name) and provider_name != "" do
      %{
        "provider_name" => provider_name,
        "model_permaslug" => model,
        "status" => 200
      }
    else
      %{}
    end
  end

  defp selected_endpoint(endpoints) when is_list(endpoints) do
    Enum.find(endpoints, %{}, fn
      %{"selected" => true} -> true
      _other -> false
    end)
  end

  defp selected_endpoint(_endpoints), do: %{}

  defp first_attempt_openrouter_provider(%{"openrouter" => %{"providers" => providers}})
       when is_list(providers) do
    Enum.find(providers, %{}, fn
      %{"status" => status} when is_integer(status) and status >= 200 and status < 300 -> true
      _other -> false
    end)
  end

  defp first_attempt_openrouter_provider(_metadata), do: %{}

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp expires_at do
    days =
      :agentic_assistant_platform_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:attempt_io_audit_retention_days, 7)

    DateTime.add(DateTime.utc_now(:second), days, :day)
  end

  defp maybe_scope_tenant(query, tenant_id) when is_integer(tenant_id),
    do: where(query, [audit], audit.tenant_id == ^tenant_id)

  defp maybe_scope_tenant(query, _tenant_id), do: query

  defp maybe_put(map, _key, value) when value in [nil, "", [], %{}], do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp status_integer(value) when is_integer(value), do: value

  defp status_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> nil
    end
  end

  defp status_integer(_value), do: nil

  defp safe_string(nil, _max), do: nil
  defp safe_string(value, max), do: value |> to_string() |> String.slice(0, max)
end
