defmodule AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshots do
  @moduledoc """
  Tenant-scoped store for compact workflow-state snapshots.

  Snapshots are diagnostic handoff state, not conversation memory. The store
  accepts only sanitized, bounded maps and enforces ownership for every linked
  chat/runtime row before insertion.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.Audit.JSONSanitizer
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.Chat.WorkflowStateSnapshot
  alias AgenticAssistantPlatformVe.Chat.WorkflowStep
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  @retention_days 7
  @snapshot_string_chars 500
  @snapshot_list_items 40
  @snapshot_map_keys 80
  @metadata_string_chars 240
  @metadata_list_items 20
  @metadata_map_keys 40

  @forbidden_payload_keys MapSet.new(~w(
    arguments
    authorization
    content
    cookie
    customer_message
    full_prompt
    header
    headers
    latest_user_message
    message
    messages
    prompt
    prompts
    provider_envelope
    provider_prompt
    provider_request
    provider_response
    raw_arguments
    raw_customer_message
    raw_message
    raw_messages
    raw_prompt
    raw_tool_arguments
    raw_tool_results
    raw_transcript
    raw_user_text
    request
    response
    set_cookie
    tool_arguments
    tool_result
    tool_results
    transcript
    transcripts
    user_content
    user_message
  ))

  def create(%Scope{} = scope, %Turn{} = turn, attrs) when is_map(attrs) or is_list(attrs) do
    do_create(scope, turn, attrs)
  end

  def create(%RuntimeScope{} = scope, %Turn{} = turn, attrs)
      when is_map(attrs) or is_list(attrs) do
    do_create(scope, turn, attrs)
  end

  def create(_scope, _turn, _attrs), do: {:error, :not_found}

  defp do_create(scope, %Turn{} = turn, attrs) do
    attrs = Map.new(attrs)

    with :ok <- ensure_turn_scope(scope, turn),
         {:ok, owner_attrs} <- owner_attrs(scope),
         {:ok, session_id} <- linked_session_id(scope, turn, attrs),
         {:ok, workflow_step_id} <- linked_workflow_step_id(scope, turn, attrs),
         {:ok, attempt_id} <- linked_attempt_id(scope, turn, attrs) do
      attrs =
        owner_attrs
        |> Map.merge(%{
          chat_session_id: session_id,
          chat_turn_id: turn.id,
          chat_turn_workflow_step_id: workflow_step_id,
          llm_attempt_id: attempt_id,
          phase: safe_string(fetch_attr(attrs, :phase), 80),
          phase_index: integer_value(fetch_attr(attrs, :phase_index)),
          state_version: safe_string(fetch_attr(attrs, :state_version), 80),
          state_hash: state_hash(fetch_attr(attrs, :state_hash)),
          snapshot: sanitize_snapshot(fetch_attr(attrs, :snapshot)),
          metadata: sanitize_metadata(fetch_attr(attrs, :metadata, %{})),
          expires_at: fetch_attr(attrs, :expires_at, expires_at())
        })
        |> Enum.reject(fn {_key, value} -> is_nil(value) end)
        |> Map.new()

      %WorkflowStateSnapshot{}
      |> WorkflowStateSnapshot.create_changeset(attrs)
      |> Repo.insert()
    end
  end

  def list_for_turn(%Scope{} = scope, %Turn{} = turn) do
    if ensure_turn_scope(scope, turn) == :ok do
      WorkflowStateSnapshot
      |> where([snapshot], snapshot.tenant_id == ^scope.tenant_id)
      |> where([snapshot], snapshot.chat_turn_id == ^turn.id)
      |> order_by([snapshot],
        asc: snapshot.phase_index,
        asc: snapshot.inserted_at,
        asc: snapshot.id
      )
      |> Repo.all()
    else
      []
    end
  end

  def list_for_turn(%RuntimeScope{} = scope, %Turn{} = turn) do
    if ensure_turn_scope(scope, turn) == :ok do
      WorkflowStateSnapshot
      |> scope_runtime_snapshot(scope)
      |> where([snapshot], snapshot.chat_turn_id == ^turn.id)
      |> order_by([snapshot],
        asc: snapshot.phase_index,
        asc: snapshot.inserted_at,
        asc: snapshot.id
      )
      |> Repo.all()
    else
      []
    end
  end

  def list_for_turn(%Scope{} = scope, turn_id) when is_integer(turn_id) do
    WorkflowStateSnapshot
    |> where([snapshot], snapshot.tenant_id == ^scope.tenant_id)
    |> where([snapshot], snapshot.chat_turn_id == ^turn_id)
    |> order_by([snapshot],
      asc: snapshot.phase_index,
      asc: snapshot.inserted_at,
      asc: snapshot.id
    )
    |> Repo.all()
  end

  def list_for_turn(%RuntimeScope{} = scope, turn_id) when is_integer(turn_id) do
    WorkflowStateSnapshot
    |> scope_runtime_snapshot(scope)
    |> where([snapshot], snapshot.chat_turn_id == ^turn_id)
    |> order_by([snapshot],
      asc: snapshot.phase_index,
      asc: snapshot.inserted_at,
      asc: snapshot.id
    )
    |> Repo.all()
  end

  def list_for_turn(_scope, _turn), do: []

  def latest_for_turn(%Scope{} = scope, %Turn{} = turn) do
    if ensure_turn_scope(scope, turn) == :ok do
      latest_for_turn_query(scope, turn.id)
      |> Repo.one()
    end
  end

  def latest_for_turn(%RuntimeScope{} = scope, %Turn{} = turn) do
    if ensure_turn_scope(scope, turn) == :ok do
      latest_for_turn_query(scope, turn.id)
      |> Repo.one()
    end
  end

  def latest_for_turn(%Scope{} = scope, turn_id) when is_integer(turn_id) do
    latest_for_turn_query(scope, turn_id)
    |> Repo.one()
  end

  def latest_for_turn(%RuntimeScope{} = scope, turn_id) when is_integer(turn_id) do
    latest_for_turn_query(scope, turn_id)
    |> Repo.one()
  end

  def latest_for_turn(_scope, _turn), do: nil

  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      WorkflowStateSnapshot
      |> where([snapshot], snapshot.tenant_id == ^scope.tenant_id)
      |> where([snapshot], snapshot.llm_attempt_id in ^ids)
      |> order_by([snapshot],
        asc: snapshot.llm_attempt_id,
        asc: snapshot.phase_index,
        asc: snapshot.id
      )
      |> Repo.all()
    end
  end

  def list_for_attempts(%RuntimeScope{} = scope, attempt_ids) when is_list(attempt_ids) do
    ids =
      attempt_ids
      |> Enum.filter(&is_integer/1)
      |> Enum.uniq()

    if ids == [] do
      []
    else
      WorkflowStateSnapshot
      |> scope_runtime_snapshot(scope)
      |> where([snapshot], snapshot.llm_attempt_id in ^ids)
      |> order_by([snapshot],
        asc: snapshot.llm_attempt_id,
        asc: snapshot.phase_index,
        asc: snapshot.id
      )
      |> Repo.all()
    end
  end

  def list_for_attempts(_scope, _attempt_ids), do: []

  def prune_expired(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    query =
      WorkflowStateSnapshot
      |> where([snapshot], snapshot.expires_at <= ^cutoff)
      |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))

    if Keyword.get(opts, :dry_run, false) do
      {:ok, Repo.aggregate(query, :count, :id)}
    else
      {count, _rows} = Repo.delete_all(query)
      {:ok, count}
    end
  end

  def backlog(opts \\ []) do
    cutoff = Keyword.get(opts, :cutoff, DateTime.utc_now(:second))

    WorkflowStateSnapshot
    |> where([snapshot], snapshot.expires_at <= ^cutoff)
    |> maybe_scope_tenant(Keyword.get(opts, :tenant_id))
    |> Repo.aggregate(:count, :id)
  end

  defp latest_for_turn_query(%Scope{} = scope, turn_id) do
    WorkflowStateSnapshot
    |> where([snapshot], snapshot.tenant_id == ^scope.tenant_id)
    |> where([snapshot], snapshot.chat_turn_id == ^turn_id)
    |> order_by([snapshot],
      desc: snapshot.phase_index,
      desc: snapshot.inserted_at,
      desc: snapshot.id
    )
    |> limit(1)
  end

  defp latest_for_turn_query(%RuntimeScope{} = scope, turn_id) do
    WorkflowStateSnapshot
    |> scope_runtime_snapshot(scope)
    |> where([snapshot], snapshot.chat_turn_id == ^turn_id)
    |> order_by([snapshot],
      desc: snapshot.phase_index,
      desc: snapshot.inserted_at,
      desc: snapshot.id
    )
    |> limit(1)
  end

  defp linked_session_id(scope, %Turn{} = turn, attrs) do
    case fetch_attr(attrs, :session) || fetch_attr(attrs, :chat_session_id) do
      nil ->
        ensure_session_exists(scope, turn.chat_session_id)

      %Session{} = session ->
        if session.id == turn.chat_session_id and session_matches_scope?(scope, session) do
          {:ok, session.id}
        else
          {:error, :not_found}
        end

      session_id when is_integer(session_id) ->
        if session_id == turn.chat_session_id do
          ensure_session_exists(scope, session_id)
        else
          {:error, :not_found}
        end
    end
  end

  defp ensure_session_exists(%Scope{} = scope, session_id) when is_integer(session_id) do
    case Repo.get_by(Session, id: session_id, tenant_id: scope.tenant_id) do
      %Session{} = session -> {:ok, session.id}
      nil -> {:error, :not_found}
    end
  end

  defp ensure_session_exists(%RuntimeScope{} = scope, session_id) when is_integer(session_id) do
    case Repo.get(Session, session_id) do
      %Session{} = session ->
        if session_matches_scope?(scope, session),
          do: {:ok, session.id},
          else: {:error, :not_found}

      nil ->
        {:error, :not_found}
    end
  end

  defp ensure_session_exists(_scope, _session_id), do: {:error, :not_found}

  defp linked_workflow_step_id(scope, %Turn{} = turn, attrs) do
    case fetch_attr(attrs, :workflow_step) || fetch_attr(attrs, :chat_turn_workflow_step_id) do
      nil -> {:ok, nil}
      %WorkflowStep{} = step -> workflow_step_id(scope, turn, step)
      id when is_integer(id) -> fetch_workflow_step_id(scope, turn, id)
    end
  end

  defp fetch_workflow_step_id(%Scope{} = scope, %Turn{} = turn, id) do
    case Repo.get_by(WorkflowStep, id: id, tenant_id: scope.tenant_id, chat_turn_id: turn.id) do
      %WorkflowStep{} = step -> {:ok, step.id}
      nil -> {:error, :not_found}
    end
  end

  defp fetch_workflow_step_id(%RuntimeScope{} = scope, %Turn{} = turn, id) do
    case WorkflowStep
         |> scope_runtime_step(scope)
         |> Repo.get_by(id: id, chat_turn_id: turn.id) do
      %WorkflowStep{} = step -> {:ok, step.id}
      nil -> {:error, :not_found}
    end
  end

  defp fetch_workflow_step_id(_scope, _turn, _id), do: {:error, :not_found}

  defp workflow_step_id(scope, %Turn{} = turn, %WorkflowStep{} = step) do
    if step.chat_turn_id == turn.id and workflow_step_matches_scope?(scope, step) do
      {:ok, step.id}
    else
      {:error, :not_found}
    end
  end

  defp linked_attempt_id(scope, %Turn{} = turn, attrs) do
    case fetch_attr(attrs, :llm_attempt) || fetch_attr(attrs, :attempt) ||
           fetch_attr(attrs, :llm_attempt_id) do
      nil -> {:ok, nil}
      %Attempt{} = attempt -> attempt_id(scope, turn, attempt)
      id when is_integer(id) -> fetch_attempt_id(scope, turn, id)
    end
  end

  defp fetch_attempt_id(%Scope{} = scope, %Turn{} = turn, id) do
    case Repo.get_by(Attempt, id: id, tenant_id: scope.tenant_id) do
      %Attempt{} = attempt -> attempt_id(scope, turn, attempt)
      nil -> {:error, :not_found}
    end
  end

  defp fetch_attempt_id(%RuntimeScope{} = scope, %Turn{} = turn, id) do
    case Attempt |> scope_runtime_attempt(scope) |> Repo.get_by(id: id) do
      %Attempt{} = attempt -> attempt_id(scope, turn, attempt)
      nil -> {:error, :not_found}
    end
  end

  defp fetch_attempt_id(_scope, _turn, _id), do: {:error, :not_found}

  defp attempt_id(scope, %Turn{} = turn, %Attempt{} = attempt) do
    cond do
      not attempt_matches_scope?(scope, attempt) ->
        {:error, :not_found}

      attempt.chat_session_id != turn.chat_session_id ->
        {:error, :not_found}

      not is_nil(attempt.user_message_id) and attempt.user_message_id != turn.user_message_id ->
        {:error, :not_found}

      true ->
        {:ok, attempt.id}
    end
  end

  defp sanitize_snapshot(%{} = snapshot) do
    snapshot
    |> JSONSanitizer.sanitize(
      max_string_chars: @snapshot_string_chars,
      max_list_items: @snapshot_list_items,
      max_map_keys: @snapshot_map_keys
    )
    |> redact_forbidden_payload()
  end

  defp sanitize_snapshot(value), do: value

  defp sanitize_metadata(%{} = metadata) do
    metadata
    |> JSONSanitizer.sanitize(
      max_string_chars: @metadata_string_chars,
      max_list_items: @metadata_list_items,
      max_map_keys: @metadata_map_keys
    )
    |> redact_forbidden_payload()
  end

  defp sanitize_metadata(value), do: value

  defp redact_forbidden_payload(%{} = map) do
    map
    |> Enum.take(@snapshot_map_keys)
    |> Map.new(fn {key, value} ->
      key = key |> to_string() |> String.slice(0, 120)

      if JSONSanitizer.normalize_key(key) in @forbidden_payload_keys do
        {key, "[REDACTED]"}
      else
        {key, redact_forbidden_payload(value)}
      end
    end)
  end

  defp redact_forbidden_payload(values) when is_list(values) do
    values
    |> Enum.take(@snapshot_list_items)
    |> Enum.map(&redact_forbidden_payload/1)
  end

  defp redact_forbidden_payload(value), do: value

  defp ensure_turn_scope(%Scope{} = scope, %Turn{} = turn) do
    if turn.scope_type in [nil, "tenant"] and turn.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(%RuntimeScope{scope_type: "tenant"} = scope, %Turn{} = turn) do
    if turn.scope_type == "tenant" and turn.tenant_id == scope.tenant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(%RuntimeScope{scope_type: "organization"} = scope, %Turn{} = turn) do
    if turn.scope_type == "organization" and
         turn.organization_id == scope.organization_id and
         turn.assistant_id == scope.assistant_id do
      :ok
    else
      {:error, :not_found}
    end
  end

  defp ensure_turn_scope(_scope, _turn), do: {:error, :not_found}

  defp owner_attrs(%Scope{} = scope) do
    {:ok,
     %{
       scope_type: "tenant",
       tenant_id: scope.tenant_id,
       organization_id: nil
     }}
  end

  defp owner_attrs(%RuntimeScope{} = scope), do: {:ok, RuntimeScope.owner_attrs(scope)}
  defp owner_attrs(_scope), do: {:error, :not_found}

  defp session_matches_scope?(%Scope{} = scope, %Session{} = session) do
    session.scope_type in [nil, "tenant"] and session.tenant_id == scope.tenant_id
  end

  defp session_matches_scope?(%RuntimeScope{scope_type: "tenant"} = scope, %Session{} = session) do
    session.scope_type == "tenant" and session.tenant_id == scope.tenant_id
  end

  defp session_matches_scope?(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Session{} = session
       ) do
    session.scope_type == "organization" and
      session.organization_id == scope.organization_id and
      session.assistant_id == scope.assistant_id
  end

  defp session_matches_scope?(_scope, _session), do: false

  defp workflow_step_matches_scope?(%Scope{} = scope, %WorkflowStep{} = step) do
    step.scope_type in [nil, "tenant"] and step.tenant_id == scope.tenant_id
  end

  defp workflow_step_matches_scope?(
         %RuntimeScope{scope_type: "tenant"} = scope,
         %WorkflowStep{} = step
       ) do
    step.scope_type == "tenant" and step.tenant_id == scope.tenant_id
  end

  defp workflow_step_matches_scope?(
         %RuntimeScope{scope_type: "organization"} = scope,
         %WorkflowStep{} = step
       ) do
    step.scope_type == "organization" and
      step.organization_id == scope.organization_id and
      step.assistant_id == scope.assistant_id
  end

  defp workflow_step_matches_scope?(_scope, _step), do: false

  defp attempt_matches_scope?(%Scope{} = scope, %Attempt{} = attempt) do
    attempt.scope_type in [nil, "tenant"] and attempt.tenant_id == scope.tenant_id
  end

  defp attempt_matches_scope?(%RuntimeScope{scope_type: "tenant"} = scope, %Attempt{} = attempt) do
    attempt.scope_type == "tenant" and attempt.tenant_id == scope.tenant_id
  end

  defp attempt_matches_scope?(
         %RuntimeScope{scope_type: "organization"} = scope,
         %Attempt{} = attempt
       ) do
    attempt.scope_type == "organization" and
      attempt.organization_id == scope.organization_id and
      attempt.assistant_id == scope.assistant_id
  end

  defp attempt_matches_scope?(_scope, _attempt), do: false

  defp scope_runtime_snapshot(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(
      query,
      [snapshot],
      snapshot.scope_type == "tenant" and snapshot.tenant_id == ^scope.tenant_id
    )
  end

  defp scope_runtime_snapshot(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [snapshot],
      snapshot.scope_type == "organization" and
        snapshot.organization_id == ^scope.organization_id and
        snapshot.assistant_id == ^scope.assistant_id
    )
  end

  defp scope_runtime_step(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(query, [step], step.scope_type == "tenant" and step.tenant_id == ^scope.tenant_id)
  end

  defp scope_runtime_step(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [step],
      step.scope_type == "organization" and
        step.organization_id == ^scope.organization_id and
        step.assistant_id == ^scope.assistant_id
    )
  end

  defp scope_runtime_attempt(query, %RuntimeScope{scope_type: "tenant"} = scope) do
    where(
      query,
      [attempt],
      attempt.scope_type == "tenant" and attempt.tenant_id == ^scope.tenant_id
    )
  end

  defp scope_runtime_attempt(query, %RuntimeScope{scope_type: "organization"} = scope) do
    where(
      query,
      [attempt],
      attempt.scope_type == "organization" and
        attempt.organization_id == ^scope.organization_id and
        attempt.assistant_id == ^scope.assistant_id
    )
  end

  defp maybe_scope_tenant(query, tenant_id) when is_integer(tenant_id),
    do: where(query, [snapshot], snapshot.tenant_id == ^tenant_id)

  defp maybe_scope_tenant(query, _tenant_id), do: query

  defp expires_at do
    days =
      :agentic_assistant_platform_ve
      |> Application.get_env(:retention, [])
      |> Keyword.get(:workflow_state_snapshot_retention_days, @retention_days)

    DateTime.add(DateTime.utc_now(:second), days, :day)
  end

  defp fetch_attr(attrs, key, default \\ nil) do
    Map.get(attrs, key, Map.get(attrs, to_string(key), default))
  end

  defp integer_value(value) when is_integer(value), do: value

  defp integer_value(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> integer
      _other -> value
    end
  end

  defp integer_value(value), do: value

  defp state_hash(value) when is_binary(value), do: String.downcase(value)

  defp state_hash(value), do: value

  defp safe_string(nil, _max), do: nil
  defp safe_string(value, max), do: value |> to_string() |> String.slice(0, max)
end
