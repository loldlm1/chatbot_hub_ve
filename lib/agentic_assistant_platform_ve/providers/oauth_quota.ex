defmodule AgenticAssistantPlatformVe.Providers.OAuthQuota do
  @moduledoc """
  Safe projection of documented account-limit observations, without a probe.

  ReqLLM's selected transport has no documented quota/reset interface. App-server
  observations can be parsed by a future trusted adapter, but neither that second
  runtime nor reset-credit consumption is enabled here. Parsing is not a live
  capability check and never changes status/0.
  """

  def status do
    %{
      state: :unavailable,
      windows: [],
      observed_at: nil,
      reset_credits: :unknown,
      reset_supported: false
    }
  end

  def reset, do: {:error, :unavailable}

  def parse_observation(observation, %DateTime{} = observed_at) when is_map(observation) do
    buckets =
      Map.get(observation, "rateLimitsByLimitId", %{"default" => observation["rateLimits"]})

    with true <- is_map(buckets) and map_size(buckets) <= 16,
         {:ok, windows} <- windows(buckets),
         {:ok, credits} <- credits(observation["rateLimitResetCredits"]) do
      {:ok,
       %{
         state: :supported,
         source: :external_observation,
         windows: windows,
         observed_at: observed_at,
         reset_credits: credits,
         reset_supported: false
       }}
    else
      _ -> {:error, :invalid_observation}
    end
  rescue
    _ -> {:error, :invalid_observation}
  end

  def parse_observation(_, _), do: {:error, :invalid_observation}

  defp windows(buckets) do
    Enum.reduce_while(buckets, {:ok, []}, fn {bucket, values}, {:ok, acc} ->
      if is_binary(bucket) and Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,100}\z/, bucket) and
           is_map(values) do
        case Enum.reduce_while(["primary", "secondary"], {:ok, []}, fn name, {:ok, found} ->
               case window(values[name], bucket, name) do
                 {:ok, nil} -> {:cont, {:ok, found}}
                 {:ok, value} -> {:cont, {:ok, found ++ [value]}}
                 _ -> {:halt, :error}
               end
             end) do
          {:ok, found} -> {:cont, {:ok, acc ++ found}}
          _ -> {:halt, :error}
        end
      else
        {:halt, :error}
      end
    end)
  end

  defp window(nil, _, _), do: {:ok, nil}

  defp window(
         %{"usedPercent" => used, "windowDurationMins" => duration, "resetsAt" => reset},
         bucket,
         name
       )
       when is_number(used) and used >= 0 and is_integer(duration) and duration > 0 and
              is_integer(reset) do
    with {:ok, at} <- DateTime.from_unix(reset) do
      {:ok,
       %{bucket: bucket, name: name, used_percent: used, window_minutes: duration, resets_at: at}}
    end
  end

  defp window(_, _, _), do: :error
  defp credits(nil), do: {:ok, :unknown}

  defp credits(%{"availableCount" => count}) when is_integer(count) and count >= 0,
    do: {:ok, %{available: count > 0, count: count}}

  defp credits(_), do: :error
end
