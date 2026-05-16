defmodule ChatbotHubVe.LLM.LiveCerebras do
  @moduledoc """
  Tenant-selectable Cerebras routes for strict staging QA.
  """

  @route_model_pairs %{
    "cerebras/gpt-oss-120b" => "gpt-oss-120b"
  }

  def route_ids do
    @route_model_pairs
    |> Map.keys()
    |> Enum.sort()
  end

  def model_options do
    [
      {"Cerebras GPT OSS 120B", "cerebras/gpt-oss-120b"}
    ]
  end

  def allowed_model?(model), do: is_binary(model) and Map.has_key?(@route_model_pairs, model)

  def api_model(route_id) when is_binary(route_id), do: Map.get(@route_model_pairs, route_id)
  def api_model(_route_id), do: nil

  def llm_opts(route_id, opts \\ [])

  def llm_opts(route_id, opts) when is_binary(route_id) do
    case api_model(route_id) do
      model when is_binary(model) ->
        [
          provider: :cerebras,
          model: model,
          live_qa: true,
          cerebras_route_id: route_id
        ]
        |> maybe_put(:live_qa_daily_attempt_limit, Keyword.get(opts, :daily_attempt_limit))

      _other ->
        []
    end
  end

  def llm_opts(_route_id, _opts), do: []

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
