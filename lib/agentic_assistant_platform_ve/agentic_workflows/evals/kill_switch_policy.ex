defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitchPolicy do
  @moduledoc """
  Query and projection helpers for Phase 66 activation kill switches.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateDecision
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GateEvaluator
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.GatePolicy
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.KillSwitch
  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RolloutGate

  def active(repo, owner_attrs, assistant_id, surface, environment, rollout_scope) do
    KillSwitch
    |> owner_scope_query(owner_attrs)
    |> where([kill_switch], kill_switch.assistant_id == ^assistant_id)
    |> where([kill_switch], kill_switch.assistant_surface == ^surface)
    |> where([kill_switch], kill_switch.environment == ^environment)
    |> where([kill_switch], kill_switch.rollout_scope == ^rollout_scope)
    |> where([kill_switch], kill_switch.status == "active")
    |> order_by([kill_switch], desc: kill_switch.set_at, desc: kill_switch.id)
    |> limit(1)
    |> repo.one()
  end

  def gate_attrs(%GatePolicy{} = policy, %KillSwitch{} = kill_switch, comparison) do
    metadata =
      kill_switch
      |> RolloutGate.kill_switch_metadata(policy)
      |> Map.put("comparison", comparison)
      |> reject_empty()

    %{
      gate_policy_ref: policy.ref,
      gate_mode: "disabled_by_kill_switch",
      status: "blocked",
      decision: "blocked_by_kill_switch",
      stale: false,
      reason_codes: [kill_switch.reason_code],
      metadata: metadata
    }
  end

  def gate_projection(%GatePolicy{} = policy, %KillSwitch{} = kill_switch) do
    policy
    |> gate_attrs(kill_switch, nil)
    |> GateEvaluator.projection()
  end

  def gate_decision(%GatePolicy{} = policy, %KillSwitch{} = kill_switch) do
    attrs = gate_attrs(policy, kill_switch, nil)

    %GateDecision{
      public_id: nil,
      gate_policy_ref: attrs.gate_policy_ref,
      gate_mode: attrs.gate_mode,
      status: attrs.status,
      decision: attrs.decision,
      reason_codes: attrs.reason_codes,
      stale: attrs.stale,
      metadata: attrs.metadata
    }
  end

  def status_projection(kill_switch, surface, environment, rollout_scope) do
    base = %{
      "active" => false,
      "gate_mode" => "default_scope",
      "assistant_surface" => surface,
      "environment" => environment,
      "rollout_scope" => rollout_scope
    }

    case kill_switch do
      %KillSwitch{} ->
        base
        |> Map.merge(%{
          "active" => true,
          "gate_mode" => "disabled_by_kill_switch",
          "public_id" => kill_switch.public_id,
          "reason_code" => kill_switch.reason_code,
          "set_at" => kill_switch.set_at && DateTime.to_iso8601(kill_switch.set_at)
        })

      nil ->
        base
    end
  end

  def safe_metadata(attrs) when is_list(attrs) do
    attrs
    |> Map.new()
    |> safe_metadata()
  end

  def safe_metadata(%{} = attrs) do
    attrs
    |> metadata_value()
    |> case do
      %{} = metadata -> Map.take(metadata, ~w(source note_hash))
      _metadata -> %{}
    end
    |> Map.put_new("source", "phase_66_kill_switch")
    |> reject_empty()
  end

  def safe_metadata(_attrs), do: %{"source" => "phase_66_kill_switch"}

  defp owner_scope_query(query, %{owner_scope_type: "tenant", tenant_id: tenant_id})
       when is_integer(tenant_id) do
    query
    |> where([kill_switch], kill_switch.owner_scope_type == "tenant")
    |> where([kill_switch], kill_switch.tenant_id == ^tenant_id)
  end

  defp owner_scope_query(query, %{owner_scope_type: "organization", organization_id: org_id})
       when is_integer(org_id) do
    query
    |> where([kill_switch], kill_switch.owner_scope_type == "organization")
    |> where([kill_switch], kill_switch.organization_id == ^org_id)
  end

  defp owner_scope_query(query, _owner_attrs) do
    where(query, [kill_switch], is_nil(kill_switch.id) and not is_nil(kill_switch.id))
  end

  defp metadata_value(%{} = attrs) do
    Map.get(attrs, :metadata, Map.get(attrs, "metadata", %{}))
  end

  defp reject_empty(map) do
    Map.reject(map, fn {_key, value} -> value in [nil, "", [], %{}] end)
  end
end
