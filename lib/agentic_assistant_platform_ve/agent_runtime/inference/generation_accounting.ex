defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.GenerationAccountingClient do
  @moduledoc false
  @callback fetch(map(), String.t()) :: {:ok, %{id: String.t(), cost: term()}} | {:error, atom()}
end

defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.GenerationAccounting do
  @moduledoc "Bounded official accounting lookup using only the originating encrypted credential copy."
  @behaviour AgenticAssistantPlatformVe.AgentRuntime.Inference.GenerationAccountingClient
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.Pricing

  @impl true
  def fetch(credentials, id, opts \\ [])

  def fetch(%{"api_key" => key}, id, opts)
      when is_binary(key) and is_binary(id) and byte_size(id) in 1..256 do
    options =
      Keyword.take(opts, [:plug]) ++
        [
          url: "https://openrouter.ai/api/v1/generation",
          params: [id: id],
          auth: {:bearer, key},
          headers: [{"accept", "application/json"}, {"accept-encoding", "identity"}],
          retry: false,
          redirect: false,
          receive_timeout: 15_000,
          connect_options: [timeout: 5_000],
          decode_body: false,
          into: &accumulate/2
        ]

    case Req.get(options) do
      {:ok, %{status: status, body: body}}
      when status in 200..299 and is_binary(body) and byte_size(body) <= 65_536 ->
        with {:ok, %{"data" => %{"id" => ^id, "total_cost" => cost}}} <-
               Jason.decode(body, floats: :decimals),
             cost = decimal_cost(cost),
             {:ok, _} <- Pricing.cost_micros(cost) do
          {:ok, %{id: id, cost: cost}}
        else
          _ -> {:error, :accounting_pending}
        end

      {:ok, %{status: status}} when status in [401, 403] ->
        {:error, :reauthorization_required}

      _ ->
        {:error, :accounting_pending}
    end
  rescue
    _ -> {:error, :accounting_pending}
  end

  def fetch(_, _, _), do: {:error, :accounting_pending}

  defp decimal_cost(%Decimal{} = cost), do: Decimal.to_string(cost, :scientific)
  defp decimal_cost(cost), do: cost

  defp accumulate({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) <= 65_536,
      do: {:cont, {request, %{response | body: body <> data}}},
      else: {:halt, {request, %{response | body: :oversized}}}
  end
end
