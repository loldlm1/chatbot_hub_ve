defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.Window do
  @moduledoc "Fits recent model context without rewriting authoritative native state or tool pairs."
  use BeamWeaver.Agent.Middleware
  alias BeamWeaver.Agent.ModelRequest
  alias BeamWeaver.Core.{Message, Tool}
  @limit 28_000
  @omitted "Older completed conversation exchanges were omitted to fit this request. Re-read missing facts when needed; never infer that a missing action succeeded."

  @impl true
  def wrap_model_call(_, request, handler) do
    groups = groups(request.messages)

    last_user =
      groups
      |> Enum.with_index()
      |> Enum.filter(fn {messages, _} -> Enum.any?(messages, &(&1.role == :user)) end)
      |> List.last()

    last_user = if last_user, do: elem(last_user, 1)
    last = length(groups) - 1

    groups =
      groups
      |> Enum.with_index()
      |> Enum.map(fn {messages, index} ->
        %{
          messages: messages,
          keep?: index in [last_user, last] or Enum.any?(messages, &(&1.role == :system))
        }
      end)

    fit(request, groups, false, handler)
  end

  defp fit(original, groups, omitted?, handler) do
    system =
      if omitted?,
        do: List.wrap(original.system_message) ++ [Message.system(@omitted)],
        else: original.system_message

    request =
      ModelRequest.override(original,
        messages: Enum.flat_map(groups, & &1.messages),
        system_message: system
      )

    cond do
      size(request) <= @limit ->
        handler.(request)

      index = Enum.find_index(groups, &(not &1.keep?)) ->
        fit(original, List.delete_at(groups, index), true, handler)

      true ->
        {:error, :input_limit}
    end
  end

  # Complete assistant-call/tool-result groups move together. Current user input,
  # the newest group, system policy and the native state/checkpoint remain exact.
  defp groups([]), do: []

  defp groups([%Message{role: :assistant, tool_calls: calls} = message | rest])
       when calls != [] do
    {results, tail} = Enum.split_while(rest, &(&1.role == :tool))
    [[message | results] | groups(tail)]
  end

  defp groups([message | rest]), do: [[message] | groups(rest)]

  defp size(request) do
    messages = List.wrap(request.system_message) ++ request.messages

    data = %{
      messages:
        Enum.map(
          messages,
          &%{
            role: &1.role,
            content: Message.text(&1),
            calls:
              Enum.map(&1.tool_calls, fn call ->
                %{name: call.name, id: call.id, args: call.args}
              end)
          }
        ),
      tools:
        Enum.map(
          request.tools,
          &%{
            name: Tool.name(&1),
            schema: Tool.input_schema(&1),
            description: Tool.description(&1)
          }
        )
    }

    byte_size(Jason.encode!(data))
  end
end
