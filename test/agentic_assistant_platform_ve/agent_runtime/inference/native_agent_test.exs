defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.NativeAgentTest do
  use ExUnit.Case, async: true
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.ChatModel
  alias BeamWeaver.{Agent, Checkpoint, Serialization}
  alias BeamWeaver.Core.Message
  alias BeamWeaver.Stream.Events

  defmodule ProbeTool do
    use BeamWeaver.Tool
    name("probe")
    description("Read synthetic compatibility facts")

    schema do
      field :value, :string
    end

    injected(:context, :context)
    concurrent(false)

    @impl true
    def invoke(_tool, %{"value" => value, context: %{test_owner: owner}}, _opts) do
      send(owner, {:probe_tool, value})
      {:ok, %{"value" => value, "available" => false, "stock" => 0}}
    end
  end

  defmodule ScriptedClient do
    def stream(_model, context, opts) do
      owner = Keyword.fetch!(opts, :test_owner)
      after_tool? = Enum.any?(context.messages, &(&1.role == :tool))
      send(owner, {:probe_dispatch, after_tool?})

      events =
        if after_tool? do
          [ReqLLM.StreamEvent.new(:text_delta, "Done")]
        else
          [
            ReqLLM.StreamEvent.new(:text_delta, "Looking up"),
            ReqLLM.StreamEvent.new(:tool_call, %{
              id: "probe_call",
              name: "probe",
              arguments: %{"value" => "zero"}
            })
          ]
        end

      finish =
        ReqLLM.StreamEvent.new(
          :finish,
          %{finish_reason: if(after_tool?, do: :stop, else: :tool_calls)},
          %{provider_meta: %{"status" => "completed"}}
        )

      {:ok, events ++ [finish], fn -> send(owner, :probe_closed) end}
    end
  end

  test "native agent pauses before its real tool node, serializes and resumes without another first dispatch" do
    saver = BeamWeaver.Checkpoint.ETS.new()

    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "fixture",
        auth: {:api_key, "PRIVATE-SYNTHETIC"},
        client: ScriptedClient
      )

    {:ok, agent} =
      Agent.build(
        model: model,
        tools: [ProbeTool],
        validate_tools: true,
        checkpointer: saver,
        interrupt_before: [:tools],
        recursion_limit: 12,
        tool_timeout: 5_000,
        step_timeout: 10_000,
        run_timeout: 30_000
      )

    opts = [
      config: %{"configurable" => %{"thread_id" => "synthetic-probe"}},
      context: %{test_owner: self()},
      model_opts: [stream: true, test_owner: self()]
    ]

    assert {:interrupted, paused} =
             Agent.stream_events(agent, %{messages: [Message.user("Run probe")]}, opts)

    assert paused.timing == :before
    assert paused.nodes == ["tools"]
    assert Enum.any?(paused.events, &match?(%{event: %Events.Token{}}, &1))
    assert_received {:probe_dispatch, false}
    assert_received :probe_closed
    refute_received {:probe_tool, _}

    assert {:ok, tuple} = Checkpoint.fetch_tuple(saver, paused.config)
    assert tuple.checkpoint["next"] == ["tools"]
    assert {:ok, encoded} = Serialization.dump(tuple.checkpoint)
    assert {:ok, restored} = Serialization.load(encoded)
    assert restored == tuple.checkpoint
    refute encoded =~ "PRIVATE-SYNTHETIC"

    restored_saver = BeamWeaver.Checkpoint.ETS.new()

    assert {:ok, restored_config} =
             Checkpoint.put(
               restored_saver,
               tuple.config,
               restored,
               tuple.metadata,
               restored["channel_versions"]
             )

    assert :ok = Checkpoint.delete_thread(saver, "synthetic-probe")

    resume_opts =
      opts |> Keyword.put(:checkpointer, restored_saver) |> Keyword.put(:config, restored_config)

    assert {:ok, result} = Agent.resume(agent, nil, resume_opts)
    assert_received {:probe_tool, "zero"}
    assert_received {:probe_dispatch, true}
    assert_received :probe_closed
    refute_received {:probe_tool, _}
    refute_received {:probe_dispatch, _}
    tool = Enum.find(result.messages, &(&1.role == :tool))

    assert Jason.decode!(Message.text(tool)) == %{
             "value" => "zero",
             "available" => false,
             "stock" => 0
           }

    assert Message.text(List.last(result.messages)) == "Done"
  end
end
