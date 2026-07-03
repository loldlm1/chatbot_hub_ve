defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CanaryPolicy do
  @moduledoc """
  Pure Phase 68 canary selection policy for assignment-backed runtime adoption.

  Selection uses only trusted server-side runtime scope and config. Browser
  params, widget state, model output, and user-supplied workflow identifiers are
  intentionally ignored by this module.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.Assistants.RuntimeScope

  @workflow_contract "planned_tool_answer"
  @surface "storefront"
  @environment "staging"
  @rollout_scope "assignment_canary"
  @strategies ~w(allowlist percentage cohort)

  def default_environment(config \\ []), do: string_option(config, :environment, @environment)

  def default_rollout_scope(config \\ []),
    do: string_option(config, :rollout_scope, @rollout_scope)

  def evaluate(attrs, config \\ [])

  def evaluate(attrs, config) when is_map(attrs) do
    runtime_scope = Map.get(attrs, :runtime_scope) || Map.get(attrs, "runtime_scope")
    workflow_contract = string_attr(attrs, :workflow_contract, @workflow_contract)
    surface = string_attr(attrs, :surface, @surface)
    environment = string_attr(attrs, :environment, default_environment(config))
    rollout_scope = string_attr(attrs, :rollout_scope, default_rollout_scope(config))
    strategy = strategy(config)

    metadata = %{
      "canary_strategy" => strategy,
      "canary_selection" => "not_selected"
    }

    cond do
      not enabled?(config) ->
        not_selected(metadata, "adoption_disabled")

      workflow_contract != @workflow_contract ->
        not_selected(metadata, "unsupported_contract")

      not match?(%RuntimeScope{scope_type: "tenant"}, runtime_scope) ->
        not_selected(metadata, "unsupported_owner_scope")

      surface != @surface ->
        not_selected(metadata, "unsupported_surface")

      environment != @environment ->
        not_selected(metadata, "unsupported_environment")

      rollout_scope != default_rollout_scope(config) ->
        not_selected(metadata, "unsupported_rollout_scope")

      strategy not in @strategies ->
        not_selected(metadata, "unsupported_canary_strategy")

      not selected?(runtime_scope, strategy, config, environment, rollout_scope) ->
        not_selected(metadata, selection_reason(strategy))

      true ->
        selected(metadata)
    end
  end

  def evaluate(_attrs, _config),
    do: not_selected(%{"canary_strategy" => "allowlist"}, "invalid_policy_input")

  defp selected(metadata) do
    {:selected,
     metadata
     |> Map.put("canary_selection", "selected")
     |> safe_metadata()}
  end

  defp not_selected(metadata, reason) do
    {:not_selected, reason,
     metadata
     |> Map.put("canary_selection", "not_selected")
     |> safe_metadata()}
  end

  defp selected?(%RuntimeScope{} = runtime_scope, "allowlist", config, _environment, _scope) do
    allowlisted?(runtime_scope, config)
  end

  defp selected?(%RuntimeScope{} = runtime_scope, "cohort", config, _environment, _scope) do
    runtime_scope
    |> trusted_keys()
    |> Enum.any?(&(&1 in list_option(config, :cohort_keys)))
  end

  defp selected?(
         %RuntimeScope{} = runtime_scope,
         "percentage",
         config,
         environment,
         rollout_scope
       ) do
    candidate_pool?(runtime_scope, config) and
      percentage_bucket(runtime_scope, environment, rollout_scope) < percentage(config)
  end

  defp selected?(_runtime_scope, _strategy, _config, _environment, _scope), do: false

  defp candidate_pool?(runtime_scope, config) do
    no_allowlist? =
      list_option(config, :tenant_public_ids) == [] and
        list_option(config, :assistant_public_ids) == []

    no_allowlist? or allowlisted?(runtime_scope, config)
  end

  defp allowlisted?(%RuntimeScope{} = runtime_scope, config) do
    runtime_scope.tenant_public_id in list_option(config, :tenant_public_ids) or
      runtime_scope.assistant_public_id in list_option(config, :assistant_public_ids)
  end

  defp trusted_keys(%RuntimeScope{} = runtime_scope) do
    [
      runtime_scope.tenant_public_id,
      runtime_scope.assistant_public_id,
      "tenant:#{runtime_scope.tenant_public_id}",
      "assistant:#{runtime_scope.assistant_public_id}"
    ]
    |> Enum.filter(&is_binary/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp percentage_bucket(%RuntimeScope{} = runtime_scope, environment, rollout_scope) do
    key =
      [
        runtime_scope.tenant_public_id,
        runtime_scope.assistant_public_id,
        environment,
        rollout_scope
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(":")

    <<bucket::unsigned-integer-size(32), _rest::binary>> = :crypto.hash(:sha256, key)
    rem(bucket, 100)
  end

  defp selection_reason("allowlist"), do: "not_allowlisted"
  defp selection_reason("cohort"), do: "not_in_cohort"
  defp selection_reason("percentage"), do: "percentage_not_selected"
  defp selection_reason(_strategy), do: "not_selected"

  defp enabled?(config), do: option(config, :enabled, false) == true

  defp strategy(config) do
    config
    |> string_option(:strategy, "allowlist")
    |> case do
      "allowlist" -> "allowlist"
      "percentage" -> "percentage"
      "cohort" -> "cohort"
      other -> other
    end
  end

  defp percentage(config) do
    case option(config, :percentage, 0) do
      value when is_integer(value) -> value |> max(0) |> min(100)
      value when is_float(value) -> value |> round() |> max(0) |> min(100)
      _other -> 0
    end
  end

  defp safe_metadata(metadata) do
    if ArtifactSafety.safe?(metadata) do
      metadata
    else
      %{
        "canary_strategy" => "allowlist",
        "canary_selection" => "not_selected"
      }
    end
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
