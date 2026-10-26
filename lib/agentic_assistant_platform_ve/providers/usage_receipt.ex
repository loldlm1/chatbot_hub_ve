defmodule AgenticAssistantPlatformVe.Providers.UsageReceipt do
  @moduledoc "Closed provider-reported facts, distinct from normalized estimates and zeros."
  alias AgenticAssistantPlatformVe.Providers.ReqLLMTransport.DispatchError

  @counts [:input_tokens, :output_tokens, :total_tokens, :cached_tokens, :reasoning_tokens]

  def observe(usage, model, opts) do
    with :ok <- observe_model(usage, opts), do: observe_usage(usage, model, opts)
  end

  defp observe_usage(%{assistant_model_only: true}, _model, _opts), do: :ok

  defp observe_usage(usage, model, opts) do
    case opts[:on_reported_usage] do
      callback when is_function(callback, 1) ->
        case callback.(project(usage, model.provider)) do
          {:error, _} -> {:error, :accounting_unavailable}
          _ -> :ok
        end

      _ ->
        :ok
    end
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    _, _ -> {:error, :accounting_unavailable}
  end

  defp observe_model(usage, opts) do
    value = if is_map(usage), do: get_in(usage, [:reported_usage, :actual_model])

    case {actual_model(value), opts[:on_reported_model]} do
      {name, callback} when is_binary(name) and is_function(callback, 1) ->
        case callback.(name) do
          {:error, _} -> {:error, :accounting_unavailable}
          _ -> :ok
        end

      _ ->
        :ok
    end
  rescue
    _ -> {:error, :accounting_unavailable}
  catch
    _, _ -> {:error, :accounting_unavailable}
  end

  def actual_model(value), do: ReqLLM.Usage.Normalize.reported_model(value)[:actual_model]

  def stream(response, _model, _opts) do
    stream =
      Stream.map(response.stream, fn
        %ReqLLM.StreamChunk{metadata: %{assistant_receipt_error: true}} ->
          raise DispatchError, reason: :accounting_unavailable

        chunk ->
          chunk
      end)

    %{response | stream: stream}
  end

  def project(usage, provider) do
    receipt = if is_map(usage), do: Map.get(usage, :reported_usage), else: nil
    receipt = if is_map(receipt), do: receipt, else: %{}
    counts = Map.new(@counts, fn key -> {key, count(receipt[key])} end)
    cost = receipt[:provider_cost]

    Map.put(
      counts,
      :provider_cost,
      if(provider == :openrouter and is_number(cost) and cost >= 0, do: cost, else: nil)
    )
  end

  defp count(value) when is_integer(value) and value >= 0 and value <= 9_223_372_036_854_775_807,
    do: value

  defp count(_), do: nil
end
