defmodule AgenticAssistantPlatformVe.Chat.TurnLifecycle do
  @moduledoc """
  Tenant-scoped persistence transitions for widget chat turns.

  This module owns durable turn state changes. The public `AgenticAssistantPlatformVe.Chat`
  facade remains responsible for orchestration and event broadcasting.
  """

  alias AgenticAssistantPlatformVe.Chat.Message
  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Error, as: LLMError
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope
  import Ecto.Query, only: [from: 2]

  @cancellation_metadata_keys ~w(
    cancellation_checkpoint
    cancellation_requested
    cancellation_requested_at
    cancellation_settled_at
    cancellation_source
  )

  def ensure_tenant(%Scope{} = scope, %Turn{} = turn) do
    if turn.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  def ensure_scope(%Scope{} = scope, %Turn{} = turn), do: ensure_tenant(scope, turn)

  def ensure_scope(%RuntimeScope{} = scope, %Turn{} = turn) do
    if runtime_turn?(scope, turn), do: :ok, else: {:error, :not_found}
  end

  def preload(%Turn{} = turn) do
    retained =
      from(m in Message,
        where: m.retention_until > ^DateTime.utc_now(:second) and m.content_redacted != ""
      )

    Repo.preload(turn, [:session, user_message: retained, assistant_message: retained],
      force: true
    )
  end

  def requeue_failed(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = turn <- preload(turn),
         %Message{} <- turn.user_message,
         true <- turn.status in ["failed", "cancelled"] do
      turn
      |> Turn.update_changeset(%{
        status: "queued",
        public_status: "searching",
        retry_count: turn.retry_count + 1,
        error_type: nil,
        error_message: nil,
        started_at: nil,
        deadline_at: nil,
        completed_at: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> clear_cancellation_metadata()
          |> ToolActivity.clear_metadata()
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      nil -> {:error, :turn_not_retryable}
      false -> {:error, :turn_not_retryable}
      {:error, _reason} = error -> error
    end
  end

  def requeue_failed(%RuntimeScope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = turn <- preload(turn),
         %Message{} <- turn.user_message,
         true <- turn.status in ["failed", "cancelled"] do
      turn
      |> Turn.update_changeset(%{
        status: "queued",
        public_status: "searching",
        retry_count: turn.retry_count + 1,
        error_type: nil,
        error_message: nil,
        started_at: nil,
        deadline_at: nil,
        completed_at: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> clear_cancellation_metadata()
          |> ToolActivity.clear_metadata()
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      nil -> {:error, :turn_not_retryable}
      false -> {:error, :turn_not_retryable}
      {:error, _reason} = error -> error
    end
  end

  def mark_running(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = turn <- preload(turn),
         true <- turn.status in ["queued", "failed"] do
      now = utc_now()

      turn
      |> Turn.update_changeset(%{
        status: "running",
        public_status: "searching",
        started_at: now,
        deadline_at: deadline_at(now),
        completed_at: nil,
        error_type: nil,
        error_message: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> clear_cancellation_metadata()
          |> ToolActivity.clear_metadata()
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      false -> {:skip, preload(turn)}
      {:error, _reason} = error -> error
    end
  end

  def mark_running(%RuntimeScope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = turn <- preload(turn),
         true <- turn.status in ["queued", "failed"] do
      now = utc_now()

      turn
      |> Turn.update_changeset(%{
        status: "running",
        public_status: "searching",
        started_at: now,
        deadline_at: deadline_at(now),
        completed_at: nil,
        error_type: nil,
        error_message: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> clear_cancellation_metadata()
          |> ToolActivity.clear_metadata()
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      false -> {:skip, preload(turn)}
      {:error, _reason} = error -> error
    end
  end

  def request_cancellation(scope, turn, opts \\ [])

  def request_cancellation(%Scope{} = scope, %Turn{} = turn, opts) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_tenant(scope, current_turn) do
      cond do
        current_turn.status == "cancelled" ->
          {:ok, preload(current_turn), :noop}

        terminal?(current_turn) ->
          {:ok, preload(current_turn), :noop}

        current_turn.status == "queued" ->
          case do_mark_cancelled(current_turn, opts) do
            {:ok, turn} -> {:ok, turn, :cancelled}
            {:error, _reason} = error -> error
          end

        current_turn.status == "running" ->
          metadata = put_cancellation_request(current_turn.metadata || %{}, opts)

          current_turn
          |> Turn.update_changeset(%{metadata: metadata})
          |> Repo.update()
          |> case do
            {:ok, turn} -> {:ok, preload(turn), :requested}
            {:error, _reason} = error -> error
          end

        true ->
          {:ok, preload(current_turn), :noop}
      end
    end
  end

  def request_cancellation(%RuntimeScope{} = scope, %Turn{} = turn, opts) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_scope(scope, current_turn) do
      cond do
        current_turn.status == "cancelled" ->
          {:ok, preload(current_turn), :noop}

        terminal?(current_turn) ->
          {:ok, preload(current_turn), :noop}

        current_turn.status == "queued" ->
          case do_mark_cancelled(current_turn, opts) do
            {:ok, turn} -> {:ok, turn, :cancelled}
            {:error, _reason} = error -> error
          end

        current_turn.status == "running" ->
          metadata = put_cancellation_request(current_turn.metadata || %{}, opts)

          current_turn
          |> Turn.update_changeset(%{metadata: metadata})
          |> Repo.update()
          |> case do
            {:ok, turn} -> {:ok, preload(turn), :requested}
            {:error, _reason} = error -> error
          end

        true ->
          {:ok, preload(current_turn), :noop}
      end
    end
  end

  def mark_cancelled(scope, turn, opts \\ [])

  def mark_cancelled(%Scope{} = scope, %Turn{} = turn, opts) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_tenant(scope, current_turn) do
      cond do
        current_turn.status == "cancelled" ->
          {:ok, preload(current_turn)}

        current_turn.status in ["queued", "running"] ->
          do_mark_cancelled(current_turn, opts)

        true ->
          {:ok, preload(current_turn)}
      end
    end
  end

  def mark_cancelled(%RuntimeScope{} = scope, %Turn{} = turn, opts) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_scope(scope, current_turn) do
      cond do
        current_turn.status == "cancelled" ->
          {:ok, preload(current_turn)}

        current_turn.status in ["queued", "running"] ->
          do_mark_cancelled(current_turn, opts)

        true ->
          {:ok, preload(current_turn)}
      end
    end
  end

  def cancellation_requested?(%Turn{} = turn) do
    cancellation_requested_metadata?(turn.metadata || %{}) or turn.status == "cancelled"
  end

  def cancellation_requested?(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_tenant(scope, current_turn) do
      cancellation_requested?(current_turn)
    else
      _error -> false
    end
  end

  def cancellation_requested?(%RuntimeScope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_scope(scope, current_turn) do
      cancellation_requested?(current_turn)
    else
      _error -> false
    end
  end

  def cancellation_requested_metadata?(metadata) when is_map(metadata) do
    metadata["cancellation_requested"] == true or metadata[:cancellation_requested] == true
  end

  def cancellation_requested_metadata?(_metadata), do: false

  def update_public_status(scope, turn, public_status, metadata \\ %{})

  def update_public_status(%Scope{} = scope, %Turn{} = turn, public_status, metadata) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_tenant(scope, current_turn) do
      if terminal?(current_turn) do
        {:ok, preload(current_turn)}
      else
        current_turn
        |> Turn.update_changeset(%{
          public_status: public_status,
          metadata: public_status_metadata(current_turn.metadata || %{}, public_status, metadata)
        })
        |> Repo.update()
        |> case do
          {:ok, turn} -> {:ok, preload(turn)}
          error -> error
        end
      end
    end
  end

  def update_public_status(%RuntimeScope{} = scope, %Turn{} = turn, public_status, metadata) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         :ok <- ensure_scope(scope, current_turn) do
      if terminal?(current_turn) do
        {:ok, preload(current_turn)}
      else
        current_turn
        |> Turn.update_changeset(%{
          public_status: public_status,
          metadata: public_status_metadata(current_turn.metadata || %{}, public_status, metadata)
        })
        |> Repo.update()
        |> case do
          {:ok, turn} -> {:ok, preload(turn)}
          error -> error
        end
      end
    end
  end

  def mark_completed(
        %Scope{} = scope,
        %Turn{} = turn,
        %Message{} = assistant_message,
        opts
      ) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         true <- completable?(current_turn, turn) do
      current_turn
      |> Turn.update_changeset(%{
        assistant_message_id: assistant_message.id,
        status: "completed",
        public_status: "completed",
        completed_at: utc_now(),
        error_type: nil,
        error_message: nil,
        metadata:
          current_turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> ToolActivity.clear_metadata()
          |> put_runtime_warnings(Keyword.get(opts, :runtime_warnings, []))
      })
      |> Repo.update()
      |> case do
        {:ok, turn} ->
          turn = preload(turn)
          _ignored = enqueue_memory_ingestion(turn)
          {:ok, turn}

        error ->
          error
      end
    else
      false -> {:ok, preload(Repo.reload!(turn))}
      {:error, _reason} = error -> error
    end
  end

  def mark_completed(
        %RuntimeScope{} = scope,
        %Turn{} = turn,
        %Message{} = assistant_message,
        opts
      ) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         true <- completable?(current_turn, turn) do
      current_turn
      |> Turn.update_changeset(%{
        assistant_message_id: assistant_message.id,
        status: "completed",
        public_status: "completed",
        completed_at: utc_now(),
        error_type: nil,
        error_message: nil,
        metadata:
          current_turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> ToolActivity.clear_metadata()
          |> put_runtime_warnings(Keyword.get(opts, :runtime_warnings, []))
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      false -> {:ok, preload(Repo.reload!(turn))}
      {:error, _reason} = error -> error
    end
  end

  defp completable?(%Turn{status: "running"}, _started_turn), do: true

  defp completable?(_current_turn, _started_turn), do: false

  defp enqueue_memory_ingestion(%Turn{status: "completed", tenant_id: tenant_id, id: turn_id}) do
    case IngestTurnWorker.enqueue(tenant_id, turn_id) do
      {:ok, _job} -> :ok
      {:error, _reason} -> :ok
    end
  end

  defp enqueue_memory_ingestion(%Turn{}), do: :ok

  def fail(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         true <- current_turn.status in ["queued", "running"],
         {:ok, turn} <-
           current_turn
           |> Turn.update_changeset(%{
             status: "failed",
             public_status: "failed",
             completed_at: utc_now(),
             error_type: Atom.to_string(error.type),
             error_message: LLMError.sanitize_message(error.message),
             metadata:
               current_turn.metadata
               |> Kernel.||(%{})
               |> ToolActivity.clear_metadata()
               |> put_failure_metadata(error)
           })
           |> Repo.update() do
      {:ok, preload(turn)}
    else
      false -> {:ok, preload(Repo.reload!(turn))}
      {:error, _reason} = error -> error
    end
  end

  def fail(%RuntimeScope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with :ok <- ensure_scope(scope, turn),
         %Turn{} = current_turn <- Repo.reload!(turn),
         true <- current_turn.status in ["queued", "running"],
         {:ok, turn} <-
           current_turn
           |> Turn.update_changeset(%{
             status: "failed",
             public_status: "failed",
             completed_at: utc_now(),
             error_type: Atom.to_string(error.type),
             error_message: LLMError.sanitize_message(error.message),
             metadata:
               current_turn.metadata
               |> Kernel.||(%{})
               |> ToolActivity.clear_metadata()
               |> put_failure_metadata(error)
           })
           |> Repo.update() do
      {:ok, preload(turn)}
    else
      false -> {:ok, preload(Repo.reload!(turn))}
      {:error, _reason} = error -> error
    end
  end

  defp runtime_turn?(%RuntimeScope{scope_type: "tenant"} = scope, %Turn{} = turn) do
    turn.scope_type == "tenant" and turn.tenant_id == scope.tenant_id and
      turn.assistant_id == scope.assistant_id
  end

  defp runtime_turn?(%RuntimeScope{scope_type: "organization"} = scope, %Turn{} = turn) do
    turn.scope_type == "organization" and turn.organization_id == scope.organization_id and
      turn.assistant_id == scope.assistant_id
  end

  defp put_failure_metadata(metadata, %LLMError{} = error) do
    metadata
    |> clear_failure_metadata()
    |> Map.put("failure_category", LLMError.failure_category(error))
    |> maybe_put_metadata("provider_retry", public_provider_retry_metadata(error))
  end

  defp maybe_put_metadata(metadata, _key, value) when is_map(value) and map_size(value) == 0,
    do: metadata

  defp maybe_put_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp clear_failure_metadata(metadata) when is_map(metadata) do
    Map.drop(metadata, ["failure_category", "provider_retry"])
  end

  defp clear_cancellation_metadata(metadata) when is_map(metadata) do
    Map.drop(metadata, @cancellation_metadata_keys)
  end

  defp put_cancellation_request(metadata, opts) when is_map(metadata) do
    metadata
    |> Map.merge(%{
      "cancellation_requested" => true,
      "cancellation_requested_at" => now_label(),
      "cancellation_source" => safe_cancellation_source(Keyword.get(opts, :source, "widget"))
    })
  end

  defp put_cancelled_metadata(metadata, opts) when is_map(metadata) do
    metadata
    |> put_cancellation_request(opts)
    |> Map.merge(%{
      "cancellation_settled_at" => now_label(),
      "cancellation_checkpoint" => safe_cancellation_checkpoint(Keyword.get(opts, :checkpoint))
    })
  end

  defp public_status_metadata(metadata, "tool_running", progress_metadata) do
    metadata
    |> ToolActivity.clear_metadata()
    |> ToolActivity.put_metadata(progress_metadata_value(progress_metadata))
    |> ToolActivity.put_progress_metadata(
      progress_metadata_phase(progress_metadata, "checking_catalog")
    )
  end

  defp public_status_metadata(metadata, "thinking", progress_metadata) do
    metadata
    |> ToolActivity.clear_metadata()
    |> ToolActivity.put_progress_metadata(
      progress_metadata_phase(progress_metadata, "understanding")
    )
  end

  defp public_status_metadata(metadata, _public_status, _progress_metadata) do
    ToolActivity.clear_metadata(metadata)
  end

  defp progress_metadata_value(%{} = metadata) do
    metadata["tool_activity_text"] || metadata[:tool_activity_text]
  end

  defp progress_metadata_value(_metadata), do: nil

  defp progress_metadata_phase(%{} = metadata, default) do
    ToolActivity.progress_phase(metadata, default)
  end

  defp progress_metadata_phase(_metadata, default), do: default

  defp public_provider_retry_metadata(%LLMError{metadata: metadata}) when is_map(metadata) do
    metadata
    |> Map.get("provider_retry", %{})
    |> case do
      retry when is_map(retry) ->
        retry
        |> Map.take(["cooldown_ms", "retry_after_ms", "source"])
        |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
        |> Map.new()

      _other ->
        %{}
    end
  end

  defp public_provider_retry_metadata(_error), do: %{}

  defp do_mark_cancelled(%Turn{} = turn, opts) do
    turn
    |> Turn.update_changeset(%{
      status: "cancelled",
      public_status: "cancelled",
      completed_at: utc_now(),
      error_type: nil,
      error_message: nil,
      metadata:
        turn.metadata
        |> Kernel.||(%{})
        |> clear_failure_metadata()
        |> ToolActivity.clear_metadata()
        |> put_cancelled_metadata(opts)
    })
    |> Repo.update()
    |> case do
      {:ok, turn} -> {:ok, preload(turn)}
      {:error, _reason} = error -> error
    end
  end

  defp terminal?(%Turn{status: status}) when status in ["completed", "failed", "cancelled"],
    do: true

  defp terminal?(_turn), do: false

  defp put_runtime_warnings(metadata, []), do: metadata

  defp put_runtime_warnings(metadata, warnings) when is_list(warnings),
    do: Map.put(metadata, "runtime_warnings", warnings)

  defp utc_now, do: DateTime.utc_now(:second)

  defp now_label, do: DateTime.to_iso8601(utc_now())

  defp safe_cancellation_source(value) when value in [:widget, "widget"], do: "widget"
  defp safe_cancellation_source(_value), do: "widget"

  defp safe_cancellation_checkpoint(value) when is_atom(value) do
    value
    |> Atom.to_string()
    |> safe_cancellation_checkpoint()
  end

  defp safe_cancellation_checkpoint(value) when is_binary(value) do
    value
    |> String.replace(~r/[^a-zA-Z0-9_.:-]/, "_")
    |> String.slice(0, 80)
  end

  defp safe_cancellation_checkpoint(_value), do: "checkpoint"

  defp deadline_at(now) do
    DateTime.add(now, turn_deadline_ms(), :millisecond)
  end

  defp turn_deadline_ms do
    :agentic_assistant_platform_ve
    |> Application.get_env(:chat, [])
    |> Keyword.get(:widget_turn_deadline_ms, 110_000)
  end
end
