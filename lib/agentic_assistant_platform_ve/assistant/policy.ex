defmodule AgenticAssistantPlatformVe.Assistant.Policy do
  @moduledoc "Validate the complete native model tool batch before routing; hard tool policy errors stop the graph."
  use BeamWeaver.Agent.Middleware
  alias AgenticAssistantPlatformVe.Assistant.{ExecutionGuard, Tools}
  alias BeamWeaver.Agent.{ModelRequest, ModelResponse, ToolCallRequest}
  alias BeamWeaver.Core.{Error, Message}
  defstruct [:scope, :guard, :input_token_budget]

  @impl true
  def name(_), do: :assistant_policy

  @impl true
  def wrap_model_call(policy, %ModelRequest{} = request, handler) do
    with :ok <- authorize(policy),
         :ok <- input_budget(policy, request),
         {:ok, %ModelResponse{} = response} <- handler.(request),
         :ok <- authorize(policy),
         :ok <- validate_response(response),
         :ok <- count_round(policy, response) do
      {:ok, response}
    else
      {:error, %Error{}} = error -> error
      {:error, reason} -> error(reason)
      _ -> error(:invalid_provider_response)
    end
  end

  @impl true
  def wrap_tool_call(policy, %ToolCallRequest{} = request, handler) do
    with :ok <- authorize(policy),
         :ok <- validate_calls([request.tool_call]) do
      result = handler.(request)

      with :ok <- authorize(policy),
           %Message{role: :tool} <- result,
           text when is_binary(text) <- Message.text(result),
           true <- String.valid?(text) and byte_size(text) <= 16_384 do
        result
      else
        {:error, reason} -> halt(reason)
        _ -> halt(:output_limit)
      end
    else
      {:error, reason} -> halt(reason)
    end
  end

  defp authorize(policy), do: ExecutionGuard.authorize_scope(policy.guard, policy.scope)

  defp input_budget(%{input_token_budget: nil}, _request), do: :ok

  defp input_budget(policy, request) do
    alias AgenticAssistantPlatformVe.Assistant.Context
    system = ModelRequest.system_prompt(request) || ""

    arguments =
      Enum.flat_map(request.messages, & &1.tool_calls) |> Enum.map(& &1.args) |> Jason.encode!()

    # Reserve tools/framing and answer capacity in addition to message text and
    # historical call arguments. This estimate is independent from billed usage.
    estimate =
      Context.estimate_tokens(request.messages) + Context.estimate_tokens(system) +
        Context.estimate_tokens(arguments) + 2_048

    if estimate <= policy.input_token_budget, do: :ok, else: {:error, :context_limit}
  rescue
    _ -> {:error, :context_limit}
  end

  defp validate_response(%ModelResponse{messages: messages, commands: []})
       when is_list(messages) and length(messages) in 1..4 do
    if Enum.all?(messages, &match?(%Message{role: :assistant}, &1)) do
      validate_calls(Enum.flat_map(messages, & &1.tool_calls))
    else
      {:error, :invalid_tool_call}
    end
  end

  defp validate_response(_), do: {:error, :invalid_provider_response}

  defp validate_calls(calls) when is_list(calls) and length(calls) <= 5 do
    ids = Enum.map(calls, &Map.get(&1, :id))

    valid =
      length(Enum.uniq(ids)) == length(ids) and
        Enum.all?(calls, fn call ->
          id = Map.get(call, :id)

          is_binary(id) and byte_size(id) in 1..64 and Regex.match?(~r/\A[A-Za-z0-9_-]+\z/, id) and
            Tools.validate_args(Map.get(call, :name), Map.get(call, :args)) == :ok and
            byte_size(Jason.encode!(Map.get(call, :args))) <= 4_096
        end)

    if valid, do: :ok, else: {:error, :invalid_tool_call}
  rescue
    _ -> {:error, :invalid_tool_call}
  end

  defp validate_calls(_), do: {:error, :invalid_tool_call}

  defp count_round(policy, response) do
    if Enum.any?(response.messages, &(&1.tool_calls != [])),
      do: ExecutionGuard.tool_round(policy.guard),
      else: :ok
  end

  defp error(reason), do: {:error, Error.new(reason, "Assistant execution stopped")}

  defp halt(reason) do
    type =
      case reason do
        %Error{type: type} -> type
        type when is_atom(type) -> type
      end

    throw({:beam_weaver_graph_error, Error.new(type, "Read-only tool execution stopped")})
  end
end
