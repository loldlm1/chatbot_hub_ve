defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RolloutGate do
  @moduledoc """
  Normalizes Phase 66 rollout gate metadata.
  """

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy

  @supported_modes ~w(default_scope metadata_only disabled_by_kill_switch)

  def supported_modes, do: @supported_modes

  def normalize(attrs \\ %{})

  def normalize(%{} = attrs) do
    mode = Map.get(attrs, "mode", Map.get(attrs, :mode, "default_scope"))
    metadata = Map.get(attrs, "metadata", Map.get(attrs, :metadata, %{}))

    cond do
      mode not in @supported_modes ->
        {:error, :unsupported_rollout_gate_mode}

      not ArtifactSafety.safe?(metadata) ->
        {:error, :unsafe_rollout_gate_metadata}

      true ->
        {:ok, %{"mode" => mode, "metadata" => safe_metadata(metadata)}}
    end
  end

  def normalize(_attrs), do: {:error, :unsupported_rollout_gate_mode}

  def kill_switch_metadata(kill_switch, policy) do
    %{
      "source" => "phase_66_kill_switch",
      "rollout_gate" => %{"mode" => "disabled_by_kill_switch"},
      "kill_switch_public_id" => kill_switch.public_id,
      "reason_code" => kill_switch.reason_code,
      "policy" => safe_policy(policy)
    }
    |> reject_empty()
  end

  defp safe_metadata(%{} = metadata) do
    metadata
    |> Map.take(~w(source reason_code))
    |> reject_empty()
  end

  defp safe_metadata(_metadata), do: %{}

  defp safe_policy(%GatePolicy{} = policy), do: GatePolicy.to_safe_map(policy)
  defp safe_policy(_policy), do: nil

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
