defmodule ChatbotHubVe.Chat.MemoryCoordinator do
  @moduledoc """
  Session memory persistence and repair orchestration.

  Pure memory extraction/update logic remains in `ChatbotHubVe.Chat.Memory`;
  this module owns tenant-scoped persistence and runtime warning conversion.
  """

  import Ecto.Query

  alias ChatbotHubVe.Chat.Memory
  alias ChatbotHubVe.Chat.Message
  alias ChatbotHubVe.Chat.Session
  alias ChatbotHubVe.Chat.SessionMemory
  alias ChatbotHubVe.Chat.SessionStore
  alias ChatbotHubVe.LLM.Error, as: LLMError
  alias ChatbotHubVe.RAG.RetrievalTrace
  alias ChatbotHubVe.Repo
  alias ChatbotHubVe.Tenants.Scope

  def get(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      Repo.get_by(SessionMemory, tenant_id: scope.tenant_id, chat_session_id: session.id)
    end
  end

  def get_or_create(%Scope{} = scope, %Session{} = session) do
    with :ok <- ensure_session_tenant(scope, session) do
      case get(scope, session) do
        %SessionMemory{} = memory ->
          {:ok, memory}

        nil ->
          %SessionMemory{}
          |> SessionMemory.create_changeset(
            Memory.empty_attrs()
            |> Map.put(:tenant_id, scope.tenant_id)
            |> Map.put(:chat_session_id, session.id)
          )
          |> Repo.insert()
          |> case do
            {:ok, memory} ->
              {:ok, memory}

            {:error, changeset} ->
              if Keyword.has_key?(changeset.errors, :chat_session_id) do
                {:ok,
                 Repo.get_by!(SessionMemory,
                   tenant_id: scope.tenant_id,
                   chat_session_id: session.id
                 )}
              else
                {:error, changeset}
              end
          end
      end
    end
  end

  def update(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Message{} = assistant_message,
        opts \\ []
      ) do
    with {:ok, memory} <- get_or_create(scope, session) do
      attrs = Memory.update_attrs(memory, user_message, assistant_message, opts)

      memory
      |> SessionMemory.update_changeset(attrs)
      |> Repo.update()
    end
  end

  def repair(%Scope{} = scope, %Session{} = session, messages) when is_list(messages) do
    with :ok <- ensure_session_tenant(scope, session),
         {:ok, memory} <- get_or_create(scope, session) do
      traces =
        RetrievalTrace
        |> where([trace], trace.tenant_id == ^scope.tenant_id)
        |> where([trace], trace.chat_session_id == ^session.id)
        |> order_by([trace], asc: trace.inserted_at, asc: trace.id)
        |> Repo.all()

      attrs = Memory.rebuild_attrs(messages, traces)

      memory
      |> SessionMemory.update_changeset(attrs)
      |> Repo.update()
    end
  end

  def maybe_update(
        %Scope{} = scope,
        %Session{} = session,
        %Message{} = user_message,
        %Message{} = assistant_message,
        grounding_context_or_opts
      ) do
    {grounding_context, update_opts} = memory_update_opts(grounding_context_or_opts)

    case update(
           scope,
           session,
           user_message,
           assistant_message,
           [grounding_context: grounding_context] ++ update_opts
         ) do
      {:ok, _memory} -> []
      {:error, reason} -> [runtime_warning("session_memory_update", reason)]
    end
  rescue
    exception -> [runtime_warning("session_memory_update", exception)]
  catch
    kind, reason -> [runtime_warning("session_memory_update", {kind, reason})]
  end

  def runtime_warning(stage, %Ecto.Changeset{} = changeset) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => "changeset_error",
      "message" =>
        changeset.errors
        |> Enum.map_join(", ", fn {field, {message, _opts}} -> "#{field} #{message}" end)
        |> LLMError.sanitize_message()
    }
  end

  def runtime_warning(stage, %{__exception__: true} = exception) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => exception |> Map.fetch!(:__struct__) |> inspect(),
      "message" => exception |> Exception.message() |> LLMError.sanitize_message()
    }
  end

  def runtime_warning(stage, reason) do
    %{
      "origin" => "hub_runtime",
      "stage" => stage,
      "error_type" => "runtime_error",
      "message" => reason |> inspect() |> LLMError.sanitize_message()
    }
  end

  defp ensure_session_tenant(%Scope{} = scope, %Session{} = session) do
    SessionStore.ensure_tenant(scope, session)
  end

  defp memory_update_opts({grounding_context, opts}) when is_list(opts),
    do: {grounding_context, opts}

  defp memory_update_opts(grounding_context), do: {grounding_context, []}
end
