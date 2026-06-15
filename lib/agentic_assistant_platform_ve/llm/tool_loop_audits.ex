defmodule AgenticAssistantPlatformVe.LLM.ToolLoopAudits do
  @moduledoc """
  Stores bounded, redacted native tool-loop semantic state for audit.

  Rows are diagnostic only. They must not become a permanent transcript store or
  a source of product facts.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.Redactor
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.ToolLoopAudit
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @retention_days 7
  @max_conclusion_chars 1_200
  @max_summary_string_chars 500
  @max_summary_list_items 20
  @max_summary_map_keys 40

  def capture_conclusion(%Scope{} = scope, %Attempt{} = attempt, attrs) when is_map(attrs) do
    with :ok <- ensure_attempt_tenant(scope, attempt),
         {:ok, summary} <- summary(attrs),
         conclusion <- conclusion(attrs),
         true <- summary != %{} or is_binary(conclusion) do
      create(scope, attempt, %{
        workflow_phase: "native_tool_loop",
        native_tool_round: nonnegative_integer(attrs[:native_tool_round]),
        evidence_status: safe_string(summary["evidence_status"], 80),
        tool_names: tool_names(summary),
        summary_redacted: summary,
        conclusion_sha256: sha256(conclusion),
        conclusion_redacted: conclusion
      })
    else
      false -> {:ok, nil}
      {:error, _reason} = error -> error
    end
  end

  def capture_conclusion(%RuntimeScope{}, %Attempt{}, attrs) when is_map(attrs), do: {:ok, nil}

  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      ToolLoopAudit
      |> where([audit], audit.tenant_id == ^scope.tenant_id)
      |> where([audit], audit.llm_attempt_id in ^ids)
      |> order_by([audit], asc: audit.llm_attempt_id, asc: audit.inserted_at, asc: audit.id)
      |> Repo.all()
      |> Enum.map(&safe_audit/1)
    end
  end

  def list_for_attempts(%RuntimeScope{}, _attempt_ids), do: []

  def prune_expired(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    query =
      ToolLoopAudit
      |> where([audit], audit.expires_at <= ^cutoff)
      |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  defp create(%Scope{} = scope, %Attempt{} = attempt, attrs) do
    attrs =
      attrs
      |> Map.put(:tenant_id, scope.tenant_id)
      |> Map.put(:chat_session_id, attempt.chat_session_id)
      |> Map.put(:user_message_id, attempt.user_message_id)
      |> Map.put(:llm_attempt_id, attempt.id)
      |> Map.put_new(:expires_at, expires_at())

    %ToolLoopAudit{}
    |> ToolLoopAudit.create_changeset(attrs)
    |> Repo.insert()
  end

  defp safe_audit(%ToolLoopAudit{} = audit) do
    %{
      id: audit.id,
      llm_attempt_id: audit.llm_attempt_id,
      workflow_phase: audit.workflow_phase,
      native_tool_round: audit.native_tool_round,
      evidence_status: audit.evidence_status,
      tool_names: audit.tool_names || [],
      summary_redacted: audit.summary_redacted || %{},
      conclusion_sha256: audit.conclusion_sha256,
      conclusion_redacted: audit.conclusion_redacted,
      expires_at: audit.expires_at,
      inserted_at: audit.inserted_at
    }
  end

  defp summary(attrs) do
    attrs
    |> Map.get(:tool_chain_summary, %{})
    |> redact_summary([])
    |> case do
      %{} = summary -> {:ok, summary}
      _other -> {:ok, %{}}
    end
  end

  defp conclusion(attrs) do
    case attrs[:tool_loop_conclusion] do
      value when is_binary(value) ->
        {redacted, _metadata} = Redactor.redact(value)

        redacted
        |> String.trim()
        |> String.slice(0, @max_conclusion_chars)
        |> case do
          "" -> nil
          text -> text
        end

      _value ->
        nil
    end
  end

  defp redact_summary(%{} = map, path) do
    map
    |> Enum.take(@max_summary_map_keys)
    |> Map.new(fn {key, value} ->
      key = key |> to_string() |> String.slice(0, 120)

      cond do
        JSONSanitizer.sensitive_key?(key) ->
          {key, "[REDACTED]"}

        JSONSanitizer.hidden_reasoning_key?(key) ->
          {key, JSONSanitizer.reasoning_metadata(value)}

        true ->
          {key, redact_summary(value, [key | path])}
      end
    end)
  end

  defp redact_summary(values, path) when is_list(values) do
    values
    |> Enum.take(@max_summary_list_items)
    |> Enum.map(&redact_summary(&1, path))
  end

  defp redact_summary(value, path) when is_binary(value) do
    value
    |> JSONSanitizer.redact_string(path)
    |> String.slice(0, @max_summary_string_chars)
  end

  defp redact_summary(value, _path) when is_integer(value) or is_boolean(value) or is_nil(value),
    do: value

  defp redact_summary(value, _path) when is_float(value), do: value

  defp redact_summary(value, _path),
    do: value |> inspect() |> String.slice(0, @max_summary_string_chars)

  defp tool_names(%{"tools_called" => values}) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.slice(&1, 0, 80))
    |> Enum.take(8)
  end

  defp tool_names(_summary), do: []

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  defp maybe_scope_tenant(query, id) when is_integer(id),
    do: where(query, [audit], audit.tenant_id == ^id)

  defp maybe_scope_tenant(query, _id), do: query

  defp expires_at, do: DateTime.add(DateTime.utc_now(:second), @retention_days, :day)

  defp nonnegative_integer(value) when is_integer(value) and value >= 0, do: value
  defp nonnegative_integer(_value), do: 0

  defp safe_string(value, limit) when is_binary(value), do: String.slice(value, 0, limit)
  defp safe_string(_value, _limit), do: nil

  defp sha256(nil), do: nil

  defp sha256(value) when is_binary(value),
    do: :crypto.hash(:sha256, value) |> Base.encode16(case: :lower)
end
