defmodule ChatbotHubVe.LLM.Providers.Fake do
  @behaviour ChatbotHubVe.LLM.Provider

  alias ChatbotHubVe.LLM.Error
  alias ChatbotHubVe.LLM.Request
  alias ChatbotHubVe.LLM.Response
  alias ChatbotHubVe.LLM.Usage

  @provider "fake"
  @default_content "Gracias por escribir. Puedo ayudarte con preguntas sobre productos y la tienda. Para stock, precios, envios, devoluciones o politicas necesito consultar informacion conectada en una siguiente fase, asi que no voy a inventar esos datos. Cuentame que producto estas buscando o que duda tienes y te oriento con gusto."

  @impl true
  def complete(%Request{} = request, opts) do
    case simulated_error(request, opts) do
      nil ->
        content = bounded_content(request)
        usage = Usage.estimate(request.messages, content)

        Response.new(%{
          content: content,
          provider: @provider,
          model: request.model || "fake:test",
          usage: usage,
          latency_ms: 0,
          metadata: %{"deterministic" => true}
        })

      type ->
        {:error, Error.new(type)}
    end
  end

  defp simulated_error(%Request{} = request, opts) do
    Keyword.get(opts, :simulate_error) ||
      request.metadata["simulate_error"] ||
      request.metadata[:simulate_error]
  end

  defp bounded_content(%Request{} = request) do
    max_characters =
      request.max_output_tokens
      |> normalize_max_output_tokens()
      |> Kernel.*(4)

    String.slice(@default_content, 0, max_characters)
  end

  defp normalize_max_output_tokens(value) when is_integer(value) and value > 0, do: value
  defp normalize_max_output_tokens(_value), do: 240
end
