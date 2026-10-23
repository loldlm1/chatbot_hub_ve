defmodule AgenticAssistantPlatformVe.AgentRuntime.ExecutionContext do
  @moduledoc "Reconstructs current retrieval authority from the persisted run and active chat session."
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{Assistants, Repo, Tenants}
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Scope}

  def load(lease), do: Admission.with_lease(lease, &load!/2)

  @doc false
  def load!(run, now) do
    session = Scope.session!(Scope.of(run), run.chat_session_id, now)

    scope =
      case Scope.of(run) do
        {:tenant, id} ->
          Tenants.get_tenant!(id) |> Tenants.scope_for_tenant()

        {:organization, _} ->
          assistant =
            Assistants.get_assistant(session.assistant_id) || Repo.rollback(:scope_unavailable)

          case RuntimeScope.from_organization_assistant(assistant) do
            {:ok, scope} -> scope
            _ -> Repo.rollback(:scope_unavailable)
          end
      end

    allowed =
      case scope do
        %RuntimeScope{allowed_tenant_ids: ids} -> ids
        %Tenants.Scope{tenant_id: id} -> [id]
      end

    # Saved model/tool messages may still contain these snapshots. Fail before
    # resuming, sending or publishing rather than filtering only the final cards.
    if Repo.exists?(
         from(e in AgenticAssistantPlatformVe.AgentRuntime.CatalogEvidence.Row,
           where: e.run_id == ^run.id and e.source_tenant_id not in ^allowed
         ),
         log: false
       ),
       do: Repo.rollback(:knowledge_scope_changed)

    %{run: run, session: session, scope: scope, allowed_tenant_ids: allowed}
  end
end
