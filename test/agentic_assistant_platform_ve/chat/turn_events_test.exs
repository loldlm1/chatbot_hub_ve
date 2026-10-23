defmodule AgenticAssistantPlatformVe.Chat.TurnEventsTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.Chat.ToolActivity
  alias AgenticAssistantPlatformVe.Chat.TurnEvents
  alias AgenticAssistantPlatformVe.Chat.StreamEvent

  test "workflow progress events use fixed safe public labels" do
    event =
      TurnEvents.progress_event("planning", %{
        "prompt" => "secret prompt",
        "reasoning" => "hidden chain",
        "tool_args" => %{"token" => "aapv_wgt_secret"}
      })

    assert %StreamEvent{type: :workflow_progress, metadata: metadata} = event

    assert metadata["workflow_progress"] == %{
             "phase_id" => "planning",
             "label" => "Organizando la mejor respuesta",
             "state" => "active"
           }

    refute inspect(metadata) =~ "secret prompt"
    refute inspect(metadata) =~ "hidden chain"
    refute inspect(metadata) =~ "aapv_wgt_secret"
  end

  test "unknown workflow progress phases fall back to understanding" do
    assert %{
             "phase_id" => "understanding",
             "label" => "Entendiendo tu consulta",
             "state" => "active"
           } = ToolActivity.progress_metadata("raw_provider_payload")["workflow_progress"]
  end

  test "phase 53 workflow progress phases expose only fixed public labels" do
    assert %{
             "capability_review" => %{
               "phase_id" => "capability_review",
               "label" => "Revisando capacidades disponibles",
               "state" => "active"
             },
             "validating_evidence" => %{
               "phase_id" => "validating_evidence",
               "label" => "Validando evidencia disponible",
               "state" => "active"
             },
             "preparing_answer" => %{
               "phase_id" => "preparing_answer",
               "label" => "Preparando respuesta",
               "state" => "active"
             },
             "long_wait" => %{
               "phase_id" => "long_wait",
               "label" => "Esto esta tardando mas de lo normal",
               "state" => "waiting"
             },
             "degraded_wait" => %{
               "phase_id" => "degraded_wait",
               "label" => "Seguimos trabajando; puedes detener si lo prefieres",
               "state" => "degraded"
             },
             "recovery_check" => %{
               "phase_id" => "recovery_check",
               "label" => "Revisando una ruta segura",
               "state" => "active"
             }
           } =
             Map.new(
               ~w(capability_review validating_evidence preparing_answer long_wait degraded_wait recovery_check),
               fn phase ->
                 {phase, ToolActivity.progress_metadata(phase)["workflow_progress"]}
               end
             )
  end

  test "initial tool-running events preserve old tool event and add progress" do
    turn = %AgenticAssistantPlatformVe.Chat.Turn{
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
