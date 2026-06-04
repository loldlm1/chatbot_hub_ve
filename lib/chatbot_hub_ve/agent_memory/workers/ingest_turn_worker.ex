defmodule ChatbotHubVe.AgentMemory.Workers.IngestTurnWorker do
  @moduledoc """
  Persists safe AgentMemory events for completed chat turns.

  The job arguments contain only tenant and turn IDs. Raw customer text,
  provider prompts, provider responses, credentials, and headers are never
  placed in Oban args.
  """

  use Oban.Worker, queue: :agent_memory, max_attempts: 3

  @job_kind "agent_memory_ingest_turn"

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.EventBuilder
  alias ChatbotHubVe.AgentMemory.Workers.DeriveMemoryWorker
  alias ChatbotHubVe.Chat
  alias ChatbotHubVe.Chat.Turn
  alias ChatbotHubVe.Tenants
  alias ChatbotHubVe.Tenants.Scope

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id}})
      when is_integer(tenant_id) and is_integer(turn_id) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case Chat.get_turn(scope, turn_id) do
      %Turn{status: "completed"} = turn ->
        ingest_completed_turn(scope, turn)

      %Turn{} ->
        :ok

      nil ->
        {:cancel, "Chat turn not found"}
    end
  end

  def perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "chat_turn_id" => turn_id}})
      when is_integer(tenant_id) and is_integer(turn_id) do
    perform(%Oban.Job{args: %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id}})
  end

  def perform(%Oban.Job{}), do: {:cancel, "AgentMemory ingestion args missing"}

  def enqueue(tenant_id, turn_id) when is_integer(tenant_id) and is_integer(turn_id) do
    %{"tenant_id" => tenant_id, "memory_chat_turn_id" => turn_id, "job_kind" => @job_kind}
    |> new(
      unique: [
        period: 300,
        keys: [:memory_chat_turn_id],
        states: [:available, :scheduled, :executing, :completed]
      ]
    )
    |> Oban.insert()
  end

  defp ingest_completed_turn(%Scope{} = scope, %Turn{} = turn) do
    with {:ok, memory_session} <- AgentMemory.upsert_session(scope, turn.session),
         {:ok, shopper_peer} <-
           AgentMemory.upsert_peer(scope, EventBuilder.shopper_peer_attrs(turn)),
         {:ok, assistant_peer} <-
           AgentMemory.upsert_peer(scope, EventBuilder.assistant_peer_attrs(turn)),
         {:ok, event_attrs} <-
           EventBuilder.build_turn_events(turn,
             shopper_peer: shopper_peer,
             assistant_peer: assistant_peer
           ),
         :ok <- append_events(scope, memory_session, event_attrs),
         {:ok, _job_or_skip} <- enqueue_derivation(scope, memory_session) do
      :ok
    else
      {:error, {:unsafe_metadata, _path}} ->
        {:cancel, "AgentMemory event builder rejected unsafe metadata"}

      {:error, :turn_not_completed} ->
        :ok

      {:error, :invalid_turn} ->
        {:cancel, "AgentMemory event builder rejected invalid turn"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp append_events(%Scope{} = scope, memory_session, event_attrs) do
    Enum.reduce_while(event_attrs, :ok, fn attrs, :ok ->
      case AgentMemory.append_event(scope, memory_session, attrs) do
        {:ok, _event} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp enqueue_derivation(%Scope{} = scope, memory_session) do
    if ChatbotHubVe.AgentMemory.Deriver.enabled?() do
      DeriveMemoryWorker.enqueue(scope.tenant_id, memory_session.id)
    else
      {:ok, :disabled}
    end
  end
end
