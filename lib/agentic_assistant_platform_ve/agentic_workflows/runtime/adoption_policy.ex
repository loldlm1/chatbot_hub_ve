defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionPolicy do
  @moduledoc """
  Pure Phase 67 policy for deciding whether live chat may try assignment-backed
  `planned_tool_answer` execution.

  This module does not load assignments or inspect request params. Callers pass
  trusted server-side runtime scope and rollout inputs.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.AdoptionMetadata
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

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

    cond do
      not enabled?(config) ->
        static(base_metadata, "adoption_disabled")

      workflow_contract != @workflow_contract ->
        static(base_metadata, "unsupported_contract")

      not match?(%RuntimeScope{scope_type: "tenant"}, runtime_scope) ->
        static(base_metadata, "unsupported_owner_scope")

      surface != @surface ->
        static(base_metadata, "unsupported_surface")

      environment != @environment ->
        static(base_metadata, "unsupported_environment")

      environment == "production" ->
        static(base_metadata, "unsupported_environment")

      rollout_scope != default_rollout_scope(config) ->
        static(base_metadata, "unsupported_rollout_scope")

      not allowlisted?(runtime_scope, config) ->
        static(base_metadata, "not_allowlisted")

      true ->
        {:assignment_runtime_candidate,
         Map.put(base_metadata, "adoption_decision", "assignment_runtime_candidate")}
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

  defp enabled?(config), do: option(config, :enabled, false) == true

  defp allowlisted?(%RuntimeScope{} = runtime_scope, config) do
    runtime_scope.tenant_public_id in list_option(config, :tenant_public_ids) or
      runtime_scope.assistant_public_id in list_option(config, :assistant_public_ids)
  end

  defp allowlisted?(_runtime_scope, _config), do: false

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

  defp list_option(opts, key) do
    case option(opts, key, []) do
      values when is_list(values) ->
        values
        |> Enum.filter(&is_binary/1)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))

      _value ->
        []
    end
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
