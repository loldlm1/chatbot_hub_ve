defmodule AgenticAssistantPlatformVe.Assistant.BeamWeaverPrivacyTest do
  use ExUnit.Case, async: false

  alias BeamWeaver.Core.{ChatModel, Error, Tool}
  alias BeamWeaver.Graph
  alias BeamWeaver.Graph.Compiled
  alias BeamWeaver.Tracing

  @private "synthetic-private-conversation-and-tool-payload"

  defmodule Exporter do
    @behaviour BeamWeaver.Tracing.Exporter
    def export(event, run, opts) do
      send(opts[:pid], {:exported, event, run})
      :ok
    end
  end

  setup do
    old = Application.get_env(:beam_weaver, :tracing)

    Application.put_env(:beam_weaver, :tracing,
      enabled: false,
      exporter: Exporter,
      exporter_opts: [pid: self()]
    )

    Tracing.clear()

    on_exit(fn ->
      Tracing.clear()

      if old,
        do: Application.put_env(:beam_weaver, :tracing, old),
        else: Application.delete_env(:beam_weaver, :tracing)
    end)

    :ok
  end

  test "disabled policy overrides explicit model tracing before capture" do
    refute ChatModel.trace?(trace: true, exporter: Exporter)
  end

  test "tool capture is suppressed before its handler receives arguments" do
    parent = self()

    tool =
      Tool.from_function!(
        name: "read_product_facts",
        description: "Synthetic private tool",
        input_schema: %{"type" => "object", "properties" => %{"value" => %{"type" => "string"}}},
        handler: fn args, _ ->
          send(parent, {:during_tool, Tracing.Store.list()})
          {:ok, args["value"]}
        end
      )

    assert {:ok, @private} = Tool.invoke(tool, %{"value" => @private})
    assert_receive {:during_tool, []}
    assert Tracing.Store.list() == []
    refute_receive {:exported, _, _}
  end

  test "native graph keeps execution but never starts a trace when disabled" do
    parent = self()

    graph =
      Graph.new(name: "tenant_store_assistant")
      |> Graph.add_node(:model, fn state ->
        send(parent, {:during_graph, Tracing.Store.list(), Tracing.capture_context()})
        %{answer: state.input}
      end)
      |> Graph.add_edge(Graph.start(), :model)
      |> Graph.add_edge(:model, Graph.end_node())
      |> Graph.compile!()

    inherited = %Tracing.Context{
      run_id: "12345678-1234-1234-1234-123456789abc",
      trace_id: "12345678-1234-1234-1234-123456789abc",
      metadata: %{conversation: @private}
    }

    Tracing.attach_context(inherited, fn ->
      assert {:ok, %{answer: @private}} =
               Compiled.invoke(graph, %{input: @private},
                 trace: [metadata: %{conversation: @private}]
               )

      assert Tracing.capture_context() == inherited
    end)

    assert_receive {:during_graph, [], nil}
    assert Tracing.Store.list() == []
    refute_receive {:exported, _, _}
  end

  test "native graph failures keep counters and never store or export private errors" do
    parent = self()
    handler = "private-bw-failure-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach_many(
        handler,
        [[:beam_weaver, :graph, :node_failure], [:beam_weaver, :graph, :exception]],
        fn event, measurements, metadata, _ ->
          send(parent, {:failed_graph, event, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    graph =
      Graph.new(name: "tenant_store_assistant")
      |> Graph.add_node(:model, fn _ ->
        {:error, Error.new(:provider_error, @private, %{payload: @private})}
      end)
      |> Graph.add_edge(Graph.start(), :model)
      |> Graph.add_edge(:model, Graph.end_node())
      |> Graph.compile!()

    assert {:error, %Error{}} = Compiled.invoke(graph, %{})

    assert_receive {:failed_graph, [:beam_weaver, :graph, :node_failure], %{count: 1},
                    node_metadata}

    assert_receive {:failed_graph, [:beam_weaver, :graph, :exception], %{duration: _},
                    error_metadata}

    refute inspect({node_metadata, error_metadata}) =~ @private
    assert Tracing.Store.list() == []
    refute_receive {:exported, _, _}
  end

  test "graph telemetry projects errors and commands before the first handler" do
    parent = self()
    handler = "private-bw-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:beam_weaver, :graph, :exception],
        fn _, measurements, metadata, _ ->
          send(parent, {:graph_telemetry, measurements, metadata})
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler) end)

    :ok =
      BeamWeaver.Graph.Execution.Telemetry.execute(
        :exception,
        %{duration: 25, system_time: 100, unexpected: @private},
        %{
          error: Error.new(:provider_error, @private, %{payload: @private}),
          command: %{messages: [@private]},
          graph: @private,
          node: :model,
          step: 2
        }
      )

    assert_receive {:graph_telemetry, measurements, metadata}
    refute inspect({measurements, metadata}) =~ @private
    assert measurements.duration == 25
    assert metadata.node == :model
    assert metadata.step == 2
  end
end
