defmodule AgenticAssistantPlatformVe.Chat.ContextManifests do
  import Ecto.Query

  alias AgenticAssistantPlatformVe.Chat.AttemptContextManifest
  alias AgenticAssistantPlatformVe.Chat.PromptManifest
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Tenants.Scope

  def create_for_attempt(%Scope{} = scope, %Attempt{} = attempt, manifest)
      when is_map(manifest) do
    with :ok <- ensure_attempt_tenant(scope, attempt) do
      manifest = PromptManifest.scrub(manifest)

      attrs = %{
        tenant_id: scope.tenant_id,
        chat_session_id: attempt.chat_session_id,
        llm_attempt_id: attempt.id,
        workflow_phase: attempt.metadata["workflow_phase"] || "unknown",
        prompt_hash: attempt.input_hash,
        input_message_count: attempt.input_message_count,
        input_token_estimate: manifest["input_token_estimate"] || 0,
        layers: manifest["layers"] || [],
        source_tokens: manifest["source_tokens"] || %{},
        memory_snapshot: manifest["memory_snapshot"] || %{},
        summary_snapshot: manifest["summary_snapshot"] || %{},
        transcript_range: manifest["transcript_range"] || %{},
        recall: manifest["recall"] || %{},
        metadata: manifest["metadata"] || %{}
      }

      %AttemptContextManifest{}
      |> AttemptContextManifest.create_changeset(attrs)
      |> Repo.insert(on_conflict: :nothing, conflict_target: :llm_attempt_id)
    end
  end

  def create_for_attempt(_scope, _attempt, _manifest), do: {:ok, nil}

  def list_for_attempts(%Scope{} = scope, attempt_ids) when is_list(attempt_ids) do
    AttemptContextManifest
    |> where([manifest], manifest.tenant_id == ^scope.tenant_id)
    |> where([manifest], manifest.llm_attempt_id in ^attempt_ids)
    |> order_by([manifest], asc: manifest.id)
    |> Repo.all()
  end

  defp ensure_attempt_tenant(%Scope{} = scope, %Attempt{} = attempt) do
    if attempt.tenant_id == scope.tenant_id, do: :ok, else: {:error, :not_found}
  end
end
