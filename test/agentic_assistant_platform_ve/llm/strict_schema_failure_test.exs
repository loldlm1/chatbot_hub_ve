defmodule AgenticAssistantPlatformVe.LLM.StrictSchemaFailureTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.LLM.Error
  alias AgenticAssistantPlatformVe.LLM.StrictSchemaFailure

  test "classifies invalid JSON and truncation separately" do
    strict_metadata = %{"structured_output_requested" => true}

    assert StrictSchemaFailure.classify(
             Error.invalid_response("invalid", %{"contract_failure" => "invalid_json"}),
             strict_metadata
           ) == "invalid_json"

    assert StrictSchemaFailure.classify(
             Error.invalid_response("invalid", %{
               "contract_failure" => "invalid_json",
               "finish_reason" => "length"
             }),
             strict_metadata
           ) == "structured_output_truncated"
  end

  test "classifies missing content and invalid shape" do
    assert StrictSchemaFailure.classify(%{
             "contract_failure" => "missing_message_content"
           }) == "missing_message_content"

    assert StrictSchemaFailure.classify(%{
             "contract_failure" => "missing_required_fields"
           }) == "invalid_shape"

    assert StrictSchemaFailure.classify(%{
             "contract_failure" => "tool_objective_required"
           }) == "invalid_shape"
  end

  test "classifies operational failures only when tied to strict output context" do
    strict_metadata = %{"response_format_sent" => true}

    assert StrictSchemaFailure.classify(Error.timeout(), strict_metadata) == "timeout"

    assert StrictSchemaFailure.classify(Error.configuration_error(), %{}) ==
             "route_admission_failed"

    assert StrictSchemaFailure.classify(Error.unauthorized(), strict_metadata) ==
             "provider_http_error"

    assert is_nil(StrictSchemaFailure.classify(Error.timeout(), %{}))
  end
end
