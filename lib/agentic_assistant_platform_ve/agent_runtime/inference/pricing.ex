defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.Pricing do
  @moduledoc "Fail-closed text pricing qualifications; catalog averages are never spending bounds."

  def quote(model, input, output)
      when is_binary(model) and is_integer(input) and input >= 0 and
             is_integer(output) and output > 0 do
    with q when is_map(q) <-
           Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})[
             model
           ],
         true <- valid?(q, input, output),
         {:ok, prompt} <- nonnegative(q.prompt_usd_per_million),
         {:ok, completion} <- nonnegative(q.completion_usd_per_million),
         {:ok, request} <- nonnegative(q.request_usd) do
      micros =
        Decimal.Context.with(%Decimal.Context{precision: 256, rounding: :ceiling}, fn ->
          prompt
          |> Decimal.mult(input)
          |> Decimal.add(Decimal.mult(completion, q.charged_output_bound))
          |> Decimal.add(Decimal.mult(request, 1_000_000))
          |> ceiling()
        end)

      {:ok,
       %{
         micros: micros,
         provider: q.provider,
         model: model,
         input_tokens: input,
         max_tokens: output,
         valid_until: q.valid_until,
         wire_policy: %{
           "allow_fallbacks" => false,
           "require_parameters" => true,
           "data_collection" => "deny",
           "only" => [q.provider],
           "max_price" => %{
             "prompt" => q.prompt_usd_per_million,
             "completion" => q.completion_usd_per_million,
             "request" => q.request_usd
           }
         },
         qualification:
           q
           |> Map.update!(:valid_until, &DateTime.to_iso8601/1)
           |> Jason.encode!()
           |> Jason.decode!()
       }}
    else
      _ -> {:error, :pricing_unavailable}
    end
  rescue
    _ -> {:error, :pricing_unavailable}
  end

  def quote(_, _, _), do: {:error, :pricing_unavailable}

  # SDK floats have already lost the provider's original decimal evidence.
  def cost_micros(value) when is_float(value), do: {:error, :unknown_cost}

  def cost_micros(value) do
    with {:ok, decimal} <- nonnegative(value),
         micros =
           Decimal.Context.with(%Decimal.Context{precision: 256, rounding: :ceiling}, fn ->
             decimal |> Decimal.mult(1_000_000) |> ceiling()
           end),
         true <- micros <= 9_000_000_000_000_000 do
      {:ok, micros}
    else
      _ -> {:error, :unknown_cost}
    end
  rescue
    _ -> {:error, :unknown_cost}
  end

  defp valid?(q, input, output) do
    is_binary(q.provider) and byte_size(q.provider) in 1..128 and
      match?(%DateTime{}, q.valid_until) and
      DateTime.compare(q.valid_until, DateTime.utc_now()) == :gt and
      q.input_bound == "twice_wire_bytes_plus_1024" and
      q.all_billable_dimensions == "text_only_qualified" and
      is_integer(q.max_input_tokens) and q.max_input_tokens in 1..1_000_000 and
      input <= q.max_input_tokens and
      is_integer(q.max_tokens) and q.max_tokens in 1..1_000_000 and output <= q.max_tokens and
      is_integer(q.charged_output_bound) and q.charged_output_bound in q.max_tokens..10_000_000
  end

  defp nonnegative(value) when is_float(value), do: nonnegative(Float.to_string(value))
  defp nonnegative(value) when is_integer(value), do: nonnegative(Integer.to_string(value))

  defp nonnegative(value) when is_binary(value) and byte_size(value) in 1..128 do
    case Decimal.parse(value) do
      {%Decimal{coef: coef, exp: exponent} = decimal, ""}
      when is_integer(coef) and exponent in -80..80 ->
        if byte_size(Integer.to_string(coef)) <= 80 and Decimal.compare(decimal, 0) in [:eq, :gt],
          do: {:ok, decimal},
          else: :error

      _ ->
        :error
    end
  end

  defp nonnegative(_), do: :error
  defp ceiling(value), do: value |> Decimal.round(0, :ceiling) |> Decimal.to_integer()
end
