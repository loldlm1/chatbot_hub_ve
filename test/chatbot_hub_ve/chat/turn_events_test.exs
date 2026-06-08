defmodule ChatbotHubVe.Chat.TurnEventsTest do
  use ExUnit.Case, async: true

  alias ChatbotHubVe.Chat.ToolActivity
  alias ChatbotHubVe.Chat.TurnEvents
  alias ChatbotHubVe.LLM.StreamEvent

  test "workflow progress events use fixed safe public labels" do
    event =
      TurnEvents.progress_event("planning", %{
        "prompt" => "secret prompt",
        "reasoning" => "hidden chain",
        "tool_args" => %{"token" => "chv_wgt_secret"}
      })

    assert %StreamEvent{type: :workflow_progress, metadata: metadata} = event

    assert metadata["workflow_progress"] == %{
             "phase_id" => "planning",
             "label" => "Organizando la mejor respuesta",
             "state" => "active"
           }

    refute inspect(metadata) =~ "secret prompt"
    refute inspect(metadata) =~ "hidden chain"
    refute inspect(metadata) =~ "chv_wgt_secret"
  end

  test "unknown workflow progress phases fall back to understanding" do
    assert %{
             "phase_id" => "understanding",
             "label" => "Entendiendo tu consulta",
             "state" => "active"
           } = ToolActivity.progress_metadata("raw_provider_payload")["workflow_progress"]
  end

  test "initial tool-running events preserve old tool event and add progress" do
    turn = %ChatbotHubVe.Chat.Turn{
      status: "running",
      public_status: "tool_running",
      metadata: %{"tool_activity_text" => "Revisando catalogo."}
    }

    assert [
             %StreamEvent{type: :tool_call_delta},
             %StreamEvent{type: :workflow_progress, metadata: metadata}
           ] = TurnEvents.initial_events(turn)

    assert metadata["workflow_progress"]["phase_id"] == "checking_catalog"
  end
end
