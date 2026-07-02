defmodule AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RolloutGateTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.Evals.RolloutGate

  test "normalizes supported rollout gate modes" do
    assert {:ok, gate} =
             RolloutGate.normalize(%{
               "mode" => "metadata_only",
               "metadata" => %{"source" => "test"}
             })

    assert gate["mode"] == "metadata_only"
    assert gate["metadata"] == %{"source" => "test"}
  end

  test "rejects unsupported canary modes and unsafe metadata" do
    assert {:error, :unsupported_rollout_gate_mode} =
             RolloutGate.normalize(%{"mode" => "percentage_canary"})

    assert {:error, :unsafe_rollout_gate_metadata} =
             RolloutGate.normalize(%{
               "mode" => "metadata_only",
               "metadata" => %{"token" => "aapv_int_DO_NOT_STORE"}
             })
  end
end
