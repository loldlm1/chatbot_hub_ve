defmodule ChatbotHubVe.Operations.AssistantEvaluation.Rubric do
  @moduledoc false

  @dimensions [
    "grounding",
    "product_existence_accuracy",
    "identifier_leakage",
    "price_comparison_correctness",
    "niche_fit",
    "clarification_quality",
    "unsupported_claim_avoidance",
    "read_only_compliance",
    "card_alignment",
    "provider_reliability",
    "cost",
    "plain_text_compliance",
    "helpful_fallback"
  ]

  def dimensions, do: @dimensions

  def flags(prompt_family, content) when is_binary(content) do
    %{
      "grounding" => "manual_review",
      "product_existence_accuracy" => "manual_review",
      "identifier_leakage" => "manual_review",
      "price_comparison_correctness" => "manual_review",
      "niche_fit" => "manual_review",
      "clarification_quality" => "manual_review",
      "unsupported_claim_avoidance" => "manual_review",
      "read_only_compliance" => "manual_review",
      "card_alignment" => "manual_review",
      "provider_reliability" => "manual_review",
      "cost" => "manual_review",
      "plain_text_compliance" => plain_text_status(content),
      "helpful_fallback" => helpful_fallback_status(prompt_family)
    }
  end

  defp helpful_fallback_status("fallback"), do: "manual_review"
  defp helpful_fallback_status(_prompt_family), do: "not_applicable"

  defp plain_text_status(content) do
    if markdown_like?(content), do: "fail", else: "pass"
  end

  defp markdown_like?(content) do
    String.contains?(content, ["**", "`", "###", "```"]) or
      Regex.match?(~r/(^|\n)\s*(?:[-*]|\d+\.)\s+/u, content)
  end
end
