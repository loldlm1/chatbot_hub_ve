defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.FrameworkContractTest do
  use ExUnit.Case, async: true
  alias BeamWeaver.{Compaction, Serialization}

  alias BeamWeaver.Compaction.{
    Canonical,
    Checkpoint,
    InputEvent,
    Policy,
    RehydrationState,
    Semantic
  }

  alias BeamWeaver.Models.Profile
  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{ChatModel, ReqLLMClient}

  defmodule Client do
    def stream(_model, context, opts) do
      owner = Keyword.fetch!(opts, :test_owner)
      send(owner, {:request, context, opts})
      {:ok, Keyword.fetch!(opts, :test_events), fn -> send(owner, :closed) end}
    end
  end

  test "portable compaction preserves protected tail, provenance and rehydration across serialization" do
    events =
      Enum.with_index(
        [
          "Find the product. " <> String.duplicate("x", 20_000),
          "Keep the price.",
          "Show availability."
        ],
        1
      )
      |> Enum.map(fn {content, seq} ->
        provenance = %{"source" => "synthetic-fixture"}
        payload = %{content: content, tool: nil, artifact_ids: [], truncated: false}

        {:ok, event} =
          InputEvent.new(
            Map.merge(payload, %{
              event_id: BeamWeaver.Core.ID.uuidv7(),
              chat_seq: seq,
              run_agent_id: "fixture-lane",
              checkpoint_namespace: "root",
              lane_event_ordinal: seq,
              role: :user,
              provenance: provenance,
              provenance_sha256: Canonical.hash(provenance),
              content_hash: Canonical.hash(payload)
            })
          )

        event
      end)

    render = fn semantic, retained ->
      summary =
        if semantic,
          do: [%{role: "system", content: Jason.encode!(Semantic.to_map(semantic))}],
          else: []

      input = Enum.map(retained, &%{role: Atom.to_string(&1.role), content: &1.content})

      {:ok,
       Jason.encode!(%{
         model: "synthetic-fixture",
         stream: true,
         store: false,
         input: summary ++ input
       })}
    end

    summarize = fn payload ->
      [source] = payload.events
      send(self(), {:summarized, source.event_id})

      {:ok,
       %{
         version: 1,
         objective: [%{"text" => "Find the product.", "source_event_ids" => [source.event_id]}],
         user_requests: [
           %{
             "source_event_id" => source.event_id,
             "exact_excerpt" => "Find the product.",
             "secret_omission" => nil,
             "status" => "active"
           }
         ],
         constraints: [],
         decisions: [],
         progress: %{"completed" => [], "active" => [], "blocked" => [], "pending" => []},
         critical_context: [],
         errors: [],
         artifact_refs: [],
         coverage: payload.covered_range
       }, %{input_tokens: 100, output_tokens: 50}}
    end

    profile =
      Profile.new(
        provider: :fake,
        id: "synthetic-fixture",
        context_limit_kind: :separate_input,
        max_input_tokens: 50_000,
        max_output_tokens: 256
      )

    {:ok, policy} =
      Policy.new(
        recent_tail_min_tokens: 1,
        recent_tail_max_tokens: 1,
        summary_output_min_tokens: 256,
        summary_output_max_tokens: 256
      )

    {:ok, rehydration} = RehydrationState.new(%{"revision" => 0, "approved" => false})
    {:ok, original} = render.(nil, events)

    request = %{
      request_id: BeamWeaver.Core.ID.uuidv7(),
      trigger: :manual,
      thread_id: "fixture-thread",
      run_id: "fixture-run",
      root_turn_id: "fixture-turn",
      run_agent_id: "fixture-lane",
      checkpoint_namespace: "root",
      provider_connection_id: "1",
      destination_identity_hash: Canonical.hash(%{"account" => "fixture"}),
      model_profile: profile,
      rendered_request: original,
      events: events,
      rehydration_state: rehydration,
      policy: policy,
      render: render,
      summarize: summarize
    }

    assert {:ok, result} = Compaction.compact(%{}, request)
    assert result.status == :compacted
    assert_received {:summarized, _}
    refute_received {:summarized, _}
    assert result.retained_events == Enum.drop(events, 1)
    assert result.tokens_reclaimed >= policy.minimum_total_reclaim_tokens
    checkpoint = result.compaction_checkpoint
    assert checkpoint.semantic.coverage == %{first_chat_seq: 1, last_chat_seq: 1}
    assert checkpoint.rehydration_state.hash == rehydration.hash
    persisted = Checkpoint.to_map(checkpoint)
    assert {:ok, encoded} = Serialization.dump(persisted)
    assert {:ok, restored} = Serialization.load(encoded)
    assert restored == persisted
    assert restored.rehydration_state == %{"revision" => 0, "approved" => false}

    # Bad provenance cannot be silently laundered through compaction.
    invalid =
      Map.put(request, :events, [
        %{hd(events) | content_hash: Canonical.hash("changed")} | tl(events)
      ])

    assert {:error, _} = Compaction.compact(%{}, invalid)
  end

  test "BeamWeaver's public exact callback resumes persisted bytes without credentials in checkpoint" do
    exact = "{ \"stream\":true, \"model\":\"fixture\", \"input\":[], \"store\":false }"

    state = %{
      exact_body: exact,
      messages: [BeamWeaver.Core.Message.user("safe synthetic text")],
      step: 1
    }

    assert {:ok, encoded} = Serialization.dump(state)
    assert {:ok, restored} = Serialization.load(encoded)
    assert restored == state

    {:ok, model} =
      ChatModel.new(
        provider: :openai,
        model: "fixture",
        auth: {:oauth, "PRIVATE"},
        client: Client
      )

    events = [
      ReqLLM.StreamEvent.new(:text_delta, "first"),
      ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
        provider_meta: %{"status" => "completed"}
      })
    ]

    assert {:ok, stream} =
             BeamWeaver.Core.ChatModel.stream_exact_typed_events(model, restored.exact_body,
               test_owner: self(),
               test_events: events
             )

    assert [%{event: %BeamWeaver.Stream.Events.Token{text: "first"}}] = Enum.take(stream, 1)
    assert_received {:request, _, options}
    assert options[:exact_body] == exact
    assert_received :closed
    request = Finch.build(:post, "https://api.openai.com/v1/responses", [], "generated")
    assert ReqLLMClient.guard_request(model, request, options).body == exact
    assert {:error, _} = Serialization.dump(%{model: model})
    refute encoded =~ "PRIVATE"
  end
end
