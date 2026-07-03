defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy do
  @moduledoc """
  Pure Phase 67 policy for deciding whether live chat may try assignment-backed
  `planned_tool_answer` execution.

  This module does not load assignments or inspect request params. Callers pass
  trusted server-side runtime scope and rollout inputs.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryPolicy

  @app :agentic_assistant_platform_ve
  @config_key :agentic_workflow_runtime_adoption
  @workflow_contract "planned_tool_answer"
  @surface "storefront"
  @environment "staging"
  @rollout_scope "assignment_live"

  def config do
    Application.get_env(@app, @config_key, [])
  end

  def default_environment(config \\ config()),
    do: string_option(config, :environment, @environment)

  def default_rollout_scope(config \\ config()),
    do: string_option(config, :rollout_scope, @rollout_scope)

  def evaluate(attrs, config \\ config())

  def evaluate(attrs, config) when is_map(attrs) do
    runtime_scope = Map.get(attrs, :runtime_scope) || Map.get(attrs, "runtime_scope")
    workflow_contract = string_attr(attrs, :workflow_contract, @workflow_contract)
    surface = string_attr(attrs, :surface, @surface)
    environment = string_attr(attrs, :environment, default_environment(config))
    rollout_scope = string_attr(attrs, :rollout_scope, default_rollout_scope(config))

    base_metadata = base_metadata(workflow_contract, environment, rollout_scope)

    case CanaryPolicy.evaluate(
           %{
             runtime_scope: runtime_scope,
             workflow_contract: workflow_contract,
             surface: surface,
             environment: environment,
             rollout_scope: rollout_scope
           },
           config
         ) do
      {:selected, canary_metadata} ->
        {:assignment_runtime_candidate,
         base_metadata
         |> Map.merge(canary_metadata)
         |> Map.put("adoption_decision", "assignment_runtime_candidate")
         |> AdoptionMetadata.project()}

      {:not_selected, reason, canary_metadata} ->
        static(Map.merge(base_metadata, canary_metadata), reason)
    end
  end

  def evaluate(_attrs, _config),
    do:
      static(
        base_metadata(@workflow_contract, @environment, @rollout_scope),
        "invalid_policy_input"
      )

  defp static(base_metadata, reason) do
    {:static_runtime,
     base_metadata
     |> Map.put("workflow_runtime_source", "static")
     |> Map.put("adoption_decision", "static_runtime")
     |> Map.put("blocked_reason", reason)
     |> AdoptionMetadata.project()}
  end

  defp base_metadata(workflow_contract, environment, rollout_scope) do
    AdoptionMetadata.candidate(workflow_contract, environment, rollout_scope)
  end

  defp string_attr(attrs, key, default) do
    attrs
    |> option(key, default)
    |> normalize_string(default)
  end

  defp string_option(opts, key, default) do
    opts
    |> option(key, default)
    |> normalize_string(default)
  end

  defp normalize_string(value, _default) when is_binary(value), do: String.trim(value)

  defp normalize_string(value, _default) when is_atom(value),
    do: value |> Atom.to_string() |> String.trim()

  defp normalize_string(_value, default), do: default

  defp option(opts, key, default) when is_list(opts) do
    case Keyword.fetch(opts, key) do
      {:ok, value} ->
        value

      :error ->
        case List.keyfind(opts, to_string(key), 0) do
          {_key, value} -> value
          nil -> default
        end
    end
  end

  defp option(%{} = opts, key, default) do
    Map.get(opts, key, Map.get(opts, to_string(key), default))
  end

  defp option(_opts, _key, default), do: default
end
