defmodule AgenticAssistantPlatformVe.LLM.StructuredOutputAudits do
  @moduledoc """
  Stores bounded, redacted structured-output payloads for provider debugging.

  This context only captures attempts that explicitly requested strict structured
  outputs, keeps tenant scoping at the boundary, and applies transcript-aligned
  retention so provider JSON is useful for audit without becoming permanent
  conversation storage.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.Response
  alias AgenticAssistantPlatformVe.LLM.StructuredOutputAudit
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @max_excerpt_chars 4_000
  @max_string_chars 1_000
  @max_list_items 20
  @max_map_keys 40

  @doc """
  Captures a provider response body for a strict structured-output attempt.
  """
  def capture_response(scope, attempt, response, attrs \\ [])

  def capture_response(
        %Scope{} = scope,
        %Attempt{} = attempt,
        %Response{} = response,
        attrs
      ) do
    with :ok <- ensure_attempt_tenant(scope, attempt),
         true <- structured_attempt?(attempt) do
      do_capture_response(scope, attempt, response, attrs)
    else
      false -> {:ok, nil}
      {:error, _reason} = error -> error
    end
  end

  def capture_response(%RuntimeScope{}, %Attempt{}, %Response{}, _attrs), do: {:ok, nil}

  @doc """
  Captures a structured-output failure when only normalized attempt metadata is available.
  """
  def capture_failure(%Scope{} = scope, %Attempt{} = attempt, %Error{} = error) do
    with :ok <- ensure_attempt_tenant(scope, attempt),
         true <- structured_attempt?(attempt) do
      metadata = attempt.metadata || %{}

      create(scope, attempt, %{
        workflow_phase: workflow_phase(attempt),
        schema_name: metadata["structured_output_schema_name"],
        schema_sha256: metadata["structured_output_schema_sha256"],
        output_sha256: metadata["planner_output_sha256"],
        output_redacted: %{},
        output_excerpt_redacted: metadata["planner_output_excerpt_redacted"],
        parse_status: failure_parse_status(error),
        contract_failure: error.metadata["contract_failure"]
      })
    else
      false -> {:ok, nil}
      {:error, _reason} = error -> error
    end
  end

  def capture_failure(%RuntimeScope{}, %Attempt{}, %Error{}), do: {:ok, nil}

  @doc """
  Lists safe structured-output audit maps for the given tenant-scoped attempts.
  """
  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      StructuredOutputAudit
      |> where([audit], audit.tenant_id == ^scope.tenant_id)
      |> where([audit], audit.llm_attempt_id in ^ids)
      |> order_by([audit], asc: audit.llm_attempt_id, asc: audit.inserted_at, asc: audit.id)
      |> Repo.all()
      |> Enum.map(&safe_audit/1)
    end
  end

  def list_for_attempts(%RuntimeScope{}, _attempt_ids), do: []

  @doc """
  Deletes expired structured-output audit records.
  """
  def prune_expired(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    query =
      StructuredOutputAudit
      |> where([audit], audit.expires_at <= ^cutoff)
      |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp do_capture_response(scope, attempt, response, attrs) do
    raw_content = response.content || ""
    contract_failure = Keyword.get(attrs, :contract_failure)

    {parse_status, output_redacted, output_excerpt_redacted} =
      case Jason.decode(raw_content) do
        {:ok, decoded} ->
          redacted = decoded |> redact_structured([]) |> ensure_map()
          {"valid", redacted, encoded_excerpt(redacted)}

        {:error, _error} ->
          {redacted, _metadata} = Redactor.redact(raw_content)

          {Keyword.get(attrs, :parse_status, "invalid_json"), %{},
           String.slice(redacted, 0, @max_excerpt_chars)}
      end

    metadata = attempt.metadata || %{}

    create(scope, attempt, %{
      workflow_phase: workflow_phase(attempt),
      schema_name: metadata["structured_output_schema_name"],
      schema_sha256: metadata["structured_output_schema_sha256"],
      output_sha256: sha256(raw_content),
      output_redacted: output_redacted,
      output_excerpt_redacted: output_excerpt_redacted,
      parse_status: normalize_parse_status(parse_status, contract_failure),
      contract_failure: contract_failure
    })
  end

  defp create(%Scope{} = scope, %Attempt{} = attempt, attrs) do
    attrs =
      attrs
      |> Map.put(:tenant_id, scope.tenant_id)
      |> Map.put(:chat_session_id, attempt.chat_session_id)
      |> Map.put(:llm_attempt_id, attempt.id)
      |> Map.put_new(:workflow_phase, workflow_phase(attempt))
      |> Map.put_new(:output_redacted, %{})
      |> Map.put_new(:parse_status, "missing")
      |> Map.put_new(:expires_at, expires_at())

    %StructuredOutputAudit{}
    |> StructuredOutputAudit.create_changeset(attrs)
    |> Repo.insert()
  end

  defp safe_audit(%StructuredOutputAudit{} = audit) do
    %{
      id: audit.id,
      llm_attempt_id: audit.llm_attempt_id,
      workflow_phase: audit.workflow_phase,
      schema_name: audit.schema_name,
      schema_sha256: audit.schema_sha256,
      output_sha256: audit.output_sha256,
      output_redacted: audit.output_redacted || %{},
      output_excerpt_redacted: audit.output_excerpt_redacted,
      parse_status: audit.parse_status,
      contract_failure: audit.contract_failure,
      expires_at: audit.expires_at,
      inserted_at: audit.inserted_at
    }
  end

  defp redact_structured(%{} = map, path) do
    map
    |> Enum.take(@max_map_keys)
    |> Map.new(fn {key, value} ->
      key = to_string(key) |> String.slice(0, 120)

      cond do
        JSONSanitizer.sensitive_key?(key) ->
          {key, "[REDACTED]"}

        JSONSanitizer.hidden_reasoning_key?(key) ->
          {key, JSONSanitizer.reasoning_metadata(value)}

        key == "reasoning" and JSONSanitizer.hidden_reasoning_value?(value) ->
          {key, JSONSanitizer.reasoning_metadata(value)}

        true ->
          {key, redact_structured(value, [key | path])}
      end
    end)
  end

  defp redact_structured(values, path) when is_list(values) do
    values
    |> Enum.take(@max_list_items)
    |> Enum.map(&redact_structured(&1, path))
  end

  defp redact_structured(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, @max_string_chars)
  end

  defp redact_structured(value, _path)
       when is_integer(value) or is_float(value) or is_boolean(value),
       do: value

  defp redact_structured(nil, _path), do: nil

  defp redact_structured(value, _path),
    do: value |> inspect() |> String.slice(0, @max_string_chars)

  defp encoded_excerpt(%{} = value),
    do: value |> Jason.encode!() |> String.slice(0, @max_excerpt_chars)

  defp ensure_map(%{} = value), do: value
  defp ensure_map(value), do: %{"value" => value}

  defp structured_attempt?(%Attempt{metadata: metadata}) when is_map(metadata) do
    metadata["structured_output_requested"] in [true, "true"]
  end

  defp structured_attempt?(_attempt), do: false

  defp workflow_phase(%Attempt{metadata: metadata}) when is_map(metadata) do
    case metadata["workflow_phase"] || metadata["structured_output_phase"] do
      phase when phase in ["planner", "answer", "final_answer", "compaction"] -> phase
      _other -> "answer"
    end
  end

  defp workflow_phase(_attempt), do: "final_answer"

  defp failure_parse_status(%Error{metadata: %{"contract_failure" => "invalid_json"}}),
    do: "invalid_json"

  defp failure_parse_status(%Error{metadata: %{"contract_failure" => failure}})
       when is_binary(failure) and failure != "",
       do: "invalid_contract"

  defp failure_parse_status(_error), do: "missing"

  defp normalize_parse_status("valid", nil), do: "valid"
  defp normalize_parse_status("valid", _contract_failure), do: "invalid_contract"

  defp normalize_parse_status(status, _contract_failure)
       when status in ~w(invalid_json invalid_contract missing),
       do: status

  defp normalize_parse_status(_status, _contract_failure), do: "missing"

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp expires_at do
    days =
      :agentic_assistant_platform_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:structured_output_audit_retention_days, 7)

    DateTime.add(DateTime.utc_now(:second), days, :day)
  end

  defp maybe_scope_tenant(query, tenant_id) when is_integer(tenant_id),
    do: where(query, [audit], audit.tenant_id == ^tenant_id)

  defp maybe_scope_tenant(query, _tenant_id), do: query

  defp sha256(content) when is_binary(content) and content != "",
    do: :crypto.hash(:sha256, content) |> Base.encode16(case: :lower)

  defp sha256(_content), do: nil
end
