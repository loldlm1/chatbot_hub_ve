defmodule AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow do
  @moduledoc """
  Phase 67 live adapter for the supported assignment-backed
  `planned_tool_answer` template.

  The adapter validates the persisted compiled shape, annotates safe runtime
  metadata, and delegates provider/tool/persistence behavior to the current
  planned workflow runtime.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerShape
  alias AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
  alias AgenticAssistantPlatformVe.LLM.Error, as: LLMError

  def run(%{} = opts) do
    loaded = Map.fetch!(opts, :loaded_workflow)
    metadata = runtime_metadata(opts)

    with :ok <- PlannedToolAnswerShape.validate(loaded.compiled_workflow) do
      opts
      |> Map.delete(:loaded_workflow)
      |> Map.delete(:runtime_adoption_metadata)
      |> Map.update!(:attrs, &put_runtime_attr(&1, metadata))
      |> Map.update!(:llm_opts, &put_runtime_llm_opts(&1, metadata))
      |> Map.update!(:ops, &wrap_ops(&1, metadata))
      |> PlannedWorkflow.run()
    else
      {:error, issues} ->
        fail_closed(opts, "unsupported_workflow_shape", metadata, issues)
    end
  end

  defp runtime_metadata(opts) do
    opts
    |> Map.get(:runtime_adoption_metadata, %{})
    |> AdoptionMetadata.project()
  end

  defp wrap_ops(%{} = ops, metadata) do
    ops
    |> Map.update!(:build_phase_request, &wrap_build_phase_request(&1, metadata))
    |> Map.update!(:start_workflow_step, &wrap_start_workflow_step(&1, metadata))
    |> Map.update!(:complete_workflow_step, &wrap_complete_workflow_step(&1, metadata))
  end

  defp wrap_build_phase_request(fun, metadata) do
    fn scope, session, prompt, attrs, grounding_context, phase, response_format, reasoning ->
      request =
        fun.(scope, session, prompt, attrs, grounding_context, phase, response_format, reasoning)

      %{request | metadata: Map.merge(request.metadata || %{}, metadata)}
    end
  end

  defp wrap_start_workflow_step(fun, metadata) do
    fn scope, attrs, stage, step_metadata ->
      fun.(scope, attrs, stage, Map.merge(step_metadata || %{}, metadata))
    end
  end

  defp wrap_complete_workflow_step(fun, metadata) do
    fn scope, step, status, attempt, step_metadata ->
      fun.(scope, step, status, attempt, Map.merge(step_metadata || %{}, metadata))
    end
  end

  defp put_runtime_attr(attrs, metadata) when is_list(attrs) do
    Keyword.put(attrs, :agentic_workflow_runtime, metadata)
  end

  defp put_runtime_attr(%{} = attrs, metadata) do
    Map.put(attrs, :agentic_workflow_runtime, metadata)
  end

  defp put_runtime_attr(_attrs, metadata), do: [agentic_workflow_runtime: metadata]

  defp put_runtime_llm_opts(llm_opts, metadata) do
    llm_opts
    |> Keyword.new()
    |> Keyword.put(:agentic_workflow_runtime, metadata)
  end

  defp fail_closed(opts, reason, metadata, issues) do
    error =
      LLMError.provider_unavailable("Assignment-backed workflow unavailable", %{
        "workflow_runtime_source" => "assignment",
        "runtime_failure" => reason,
        "shape_issue_codes" => Enum.map(issues, & &1.code),
        "agentic_workflow_runtime" => metadata
      })

    {:error,
     %{
       session: Map.get(opts, :session),
       user_message: Map.get(opts, :user_message),
       attempts: [],
       reason: error
     }}
  end
end
