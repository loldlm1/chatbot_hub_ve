defmodule AgenticAssistantPlatformVe.TelemetryTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Telemetry

  test "safe_metadata/1 removes sensitive keys recursively" do
    metadata =
      Telemetry.safe_metadata(%{
        tenant_id: 123,
        token: "aapv_wgt_secret",
        nested: %{password: "secret", model: "openrouter/free"}
      })

    assert metadata["tenant_id"] == 123
    refute Map.has_key?(metadata, "token")
    assert metadata["nested"]["model"] == "openrouter/free"
    refute Map.has_key?(metadata["nested"], "password")
  end
end
