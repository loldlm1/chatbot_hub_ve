defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.Suite do
  @moduledoc """
  Immutable app-managed eval suite definition.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GoldenTask

  @enforce_keys [:ref, :version, :runner, :runner_version, :tasks]
  defstruct [:ref, :version, :runner, :runner_version, :tasks]

  def new(attrs) when is_map(attrs) do
    suite = struct!(__MODULE__, attrs)

    cond do
      not Enum.all?(suite.tasks, &match?(%GoldenTask{}, &1)) ->
        {:error, :invalid_golden_task}

      not ArtifactSafety.safe?(to_safe_map(suite)) ->
        {:error, :unsafe_eval_suite}

      true ->
        {:ok, suite}
    end
  end

  def to_safe_map(%__MODULE__{} = suite) do
    %{
      "ref" => suite.ref,
      "version" => suite.version,
      "runner" => suite.runner,
      "runner_version" => suite.runner_version,
      "case_count" => length(suite.tasks),
      "required_case_count" => Enum.count(suite.tasks, & &1.required),
      "optional_case_count" => Enum.count(suite.tasks, &(not &1.required)),
      "tasks" => Enum.map(suite.tasks, &GoldenTask.to_safe_map/1)
    }
  end

  def summary(%__MODULE__{} = suite) do
    suite
    |> to_safe_map()
    |> Map.drop(["tasks"])
  end
end
