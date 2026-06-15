defmodule AgenticAssistantPlatformVe.LLM.RuntimeProfile do
  alias AgenticAssistantPlatformVe.Chat.Workflow
  alias AgenticAssistantPlatformVe.LLM.RouteCatalog

  @profiles ~w(demo live_basic live_production_like live_agentic)

  def profiles, do: @profiles

  def live_profile?(profile), do: profile in (@profiles -- ["demo"])

  def chat_response_attrs(profile, model, opts \\ [])

  def chat_response_attrs("demo", _model, _opts) do
    Workflow.chat_response_attrs("demo", "planned_tool_answer", [], [])
  end

  def chat_response_attrs(profile, model, opts)
      when profile in ["live_basic", "live_production_like", "live_agentic"] and
             is_binary(model) do
    Workflow.chat_response_attrs(
      "live",
      Workflow.from_legacy_profile(profile),
      [RouteCatalog.from_legacy_model(model)],
      opts
    )
  end

  def chat_response_attrs(_profile, _model, _opts), do: chat_response_attrs("demo", nil, [])

  def summary(profile), do: Workflow.summary(Workflow.from_legacy_profile(profile))
end
