defmodule ChatbotHubVe.Chat.TurnLifecycle do
  @moduledoc """
  Tenant-scoped persistence transitions for widget chat turns.

  This module owns durable turn state changes. The public `ChatbotHubVe.Chat`
  facade remains responsible for orchestration and event broadcasting.
  """

  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  def ensure_tenant(%Scope{} = scope, %Turn{} = turn) do
    if turn.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end

  def preload(%Turn{} = turn),
    do: Repo.preload(turn, [:session, :user_message, :assistant_message])

  def requeue_failed(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = turn <- preload(turn),
         true <- turn.status == "failed" do
      turn
      |> Turn.update_changeset(%{
        status: "queued",
        public_status: "searching",
        retry_count: turn.retry_count + 1,
        error_type: nil,
        error_message: nil,
        started_at: nil,
        completed_at: nil,
        metadata: clear_failure_metadata(turn.metadata || %{})
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    else
      false -> {:error, :turn_not_retryable}
      {:error, _reason} = error -> error
    end
  end

  def mark_running(%Scope{} = scope, %Turn{} = turn) do
    with :ok <- ensure_tenant(scope, turn),
         %Turn{} = turn <- preload(turn),
         true <- turn.status in ["queued", "failed"] do
      turn
      |> Turn.update_changeset(%{
        status: "running",
        public_status: "searching",
        started_at: utc_now(),
        completed_at: nil,
        error_type: nil,
        error_message: nil,
        metadata: clear_failure_metadata(turn.metadata || %{})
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

  def update_public_status(%Scope{} = scope, %Turn{} = turn, public_status) do
    with :ok <- ensure_tenant(scope, turn) do
      turn
      |> Turn.update_changeset(%{public_status: public_status})
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    end
  end

  def mark_completed(
        %Scope{} = scope,
        %Turn{} = turn,
        %Message{} = assistant_message,
        opts
      ) do
    with :ok <- ensure_tenant(scope, turn) do
      turn
      |> Turn.update_changeset(%{
        assistant_message_id: assistant_message.id,
        status: "completed",
        public_status: "completed",
        completed_at: utc_now(),
        error_type: nil,
        error_message: nil,
        metadata:
          turn.metadata
          |> Kernel.||(%{})
          |> clear_failure_metadata()
          |> put_runtime_warnings(Keyword.get(opts, :runtime_warnings, []))
      })
      |> Repo.update()
      |> case do
        {:ok, turn} -> {:ok, preload(turn)}
        error -> error
      end
    end
  end

  def fail(%Scope{} = scope, %Turn{} = turn, %LLMError{} = error) do
    with :ok <- ensure_tenant(scope, turn),
         {:ok, turn} <-
           turn
           |> Turn.update_changeset(%{
             status: "failed",
             public_status: "failed",
             completed_at: utc_now(),
             error_type: Atom.to_string(error.type),
             error_message: LLMError.sanitize_message(error.message),
             metadata: put_failure_metadata(turn.metadata || %{}, error)
           })
           |> Repo.update() do
      {:ok, preload(turn)}
    end
  end

  defp put_failure_metadata(metadata, %LLMError{} = error) do
    metadata
    |> clear_failure_metadata()
    |> Map.put("failure_category", LLMError.failure_category(error))
    |> maybe_put_metadata("provider_retry", public_provider_retry_metadata(error))
  end

  defp maybe_put_metadata(metadata, _key, value) when value in [nil, "", []], do: metadata

  defp maybe_put_metadata(metadata, _key, value) when is_map(value) and map_size(value) == 0,
    do: metadata

  defp maybe_put_metadata(metadata, key, value), do: Map.put(metadata, key, value)

  defp clear_failure_metadata(metadata) when is_map(metadata) do
    Map.drop(metadata, ["failure_category", "provider_retry"])
  end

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

  defp put_runtime_warnings(metadata, []), do: metadata

  defp put_runtime_warnings(metadata, warnings) when is_list(warnings),
    do: Map.put(metadata, "runtime_warnings", warnings)

  defp utc_now, do: DateTime.utc_now(:second)
end
