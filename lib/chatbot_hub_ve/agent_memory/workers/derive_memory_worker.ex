defmodule ChatbotHubVe.AgentMemory.Workers.DeriveMemoryWorker do
  @moduledoc """
  Runs background AgentMemory derivation attempts for a memory session.

  Job arguments contain only tenant and AgentMemory session IDs. Redacted event
  content is loaded inside the job and sent to the configured LLM provider only
  through the specialist derivation request.
  """

  use Oban.Worker, queue: :agent_memory, max_attempts: 3

  @job_kind "agent_memory_derive_memory"

  alias ChatbotHubVe.AgentMemory
  alias ChatbotHubVe.AgentMemory.Deriver
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.Tenants

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"tenant_id" => tenant_id, "agent_memory_session_id" => memory_session_id}
      })
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    tenant = Tenants.get_tenant!(tenant_id)
    scope = Tenants.scope_for_tenant(tenant)

    case AgentMemory.get_session(scope, memory_session_id) do
      nil ->
        {:cancel, "AgentMemory session not found"}

      memory_session ->
        derive(scope, memory_session)
    end
  end

  def perform(%Oban.Job{}), do: {:cancel, "AgentMemory derivation args missing"}

  def enqueue(tenant_id, memory_session_id)
      when is_integer(tenant_id) and is_integer(memory_session_id) do
    %{
      "tenant_id" => tenant_id,
      "agent_memory_session_id" => memory_session_id,
      "job_kind" => @job_kind
    }
    |> new(
      unique: [
        period: 300,
        keys: [:agent_memory_session_id, :job_kind],
        states: [:available, :scheduled, :executing, :completed]
      ]
    )
    |> Oban.insert()
  end

  defp derive(scope, memory_session) do
    case Deriver.derive(scope, memory_session) do
      {:ok, derivation_attempt} ->
        accept(scope, memory_session, derivation_attempt)

      {:skip, _reason} ->
        :ok

      {:error, %LLMError{retryable: true} = error} ->
        {:error, error.message}

      {:error, %LLMError{} = error} ->
        {:cancel, error.message}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end

  defp accept(scope, memory_session, derivation_attempt) do
    case AgentMemory.accept_derivation_attempt(scope, memory_session, derivation_attempt) do
      {:ok, _result} ->
        :ok

      {:error, %LLMError{retryable: true} = error} ->
        {:error, error.message}

      {:error, %LLMError{} = error} ->
        {:cancel, error.message}

      {:error, reason} ->
        {:error, inspect(reason)}
    end
  end
end
