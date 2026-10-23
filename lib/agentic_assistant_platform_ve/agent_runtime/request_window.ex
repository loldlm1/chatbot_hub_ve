defmodule AgenticAssistantPlatformVe.AgentRuntime.RequestWindow do
  @moduledoc "Deterministic request-only windowing; checkpoints and catalog snapshots remain immutable."
  use BeamWeaver.Agent.Middleware
  alias BeamWeaver.Agent.ModelRequest
  alias BeamWeaver.Core.{Message, Tool}

  # Leaves provider-envelope headroom below the final 7,488-byte wire guard.
  # The actual serialized HTTP request is still checked before any send.
  @budget_bytes 6_000
  @fact_fields ~w(reference title currency price reference_currency reference_price in_stock available purchasable)

  @impl true
  def wrap_model_call(_, request, handler) do
    with {:ok, fitted} <- fit(request), do: handler.(fitted)
  end

  def fit(%ModelRequest{} = request) do
    request = if fits?(request), do: request, else: drop_old_transcript(request)
    request = if fits?(request), do: request, else: compact_catalog(request)
    if fits?(request), do: {:ok, request}, else: {:error, :input_limit}
  end

  defp drop_old_transcript(request) do
    last_user =
      request.messages
      |> Enum.with_index()
      |> Enum.reduce(-1, fn
        {%Message{role: :user, metadata: metadata}, index}, acc ->
          if metadata[:native_memory], do: acc, else: index

        _, acc ->
          acc
      end)

    messages =
      request.messages
      |> Enum.with_index()
      |> Enum.filter(fn {message, index} ->
        index >= last_user or message.role == :system or message.metadata[:native_memory] == true
      end)
      |> Enum.map(&elem(&1, 0))

    ModelRequest.override(request, messages: messages)
  end

  defp compact_catalog(request) do
    messages =
      Enum.map(request.messages, fn
        %Message{role: :tool} = message ->
          case Jason.decode(Message.text(message)) do
            {:ok, %{"products" => products}} when is_list(products) ->
              if Enum.all?(products, &is_map/1) do
                content =
                  Jason.encode!(%{"products" => Enum.map(products, &Map.take(&1, @fact_fields))})

                %{message | content: content}
              else
                message
              end

            _ ->
              message
          end

        message ->
          message
      end)

    ModelRequest.override(request, messages: messages)
  end

  defp fits?(request) do
    messages = Enum.map(List.wrap(request.system_message) ++ request.messages, &message_data/1)

    tools =
      Enum.map(
        request.tools,
        &%{
          name: Tool.name(&1),
          description: Tool.description(&1),
          parameters: Tool.input_schema(&1)
        }
      )

    byte_size(Jason.encode!(%{messages: messages, tools: tools})) <= @budget_bytes
  end

  defp message_data(message) do
    calls = Enum.map(message.tool_calls, &%{id: &1.id, name: &1.name, args: &1.args})

    %{
      role: message.role,
      content: Message.text(message),
      tool_calls: calls,
      tool_call_id: message.tool_call_id
    }
  end
end
