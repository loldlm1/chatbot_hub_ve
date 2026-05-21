defmodule ChatbotHubVe.Operations.AssistantEvaluation.Corpus do
  @moduledoc false

  @default_dir Path.join(:code.priv_dir(:chatbot_hub_ve), "assistant_evaluation/corpora")
  @unsafe_keys MapSet.new(~w(
    assistant_text
    customer_text
    full_transcript
    messages
    prompt
    provider_payload
    provider_request
    provider_response
    raw_prompt
    raw_transcript
    transcript
  ))
  @max_turns 8
  @max_turn_characters 500
  @max_scenarios 40

  def default_dir, do: @default_dir

  def load(id, opts \\ []) when is_binary(id) do
    corpus_dir = Keyword.get(opts, :corpus_dir, @default_dir)
    path = Path.join(corpus_dir, "#{id}.json")

    with {:ok, body} <- File.read(path),
         {:ok, decoded} <- Jason.decode(body),
         {:ok, corpus} <- from_map(decoded) do
      {:ok, Map.put(corpus, :path, path)}
    else
      {:error, %Jason.DecodeError{} = error} -> {:error, {:invalid_corpus_json, error.data}}
      {:error, :enoent} -> {:error, {:corpus_not_found, id}}
      {:error, reason} -> {:error, reason}
    end
  end

  def from_map(%{} = source) do
    with :ok <- reject_unsafe_keys(source),
         {:ok, id} <- required_string(source, "id"),
         {:ok, track} <- required_string(source, "track"),
         {:ok, scenarios} <- scenarios(source["scenarios"]),
         {:ok, default_behavior} <- behavior(source["default_behavior"] || %{}) do
      {:ok,
       %{
         id: id,
         version: integer(source["version"], 1),
         track: track,
         description: string(source["description"]),
         default_behavior: default_behavior,
         expected_tenant_setup: map(source["expected_tenant_setup"]),
         scenarios: scenarios
       }}
    end
  end

  def from_map(_source), do: {:error, :invalid_corpus}

  def to_cases(corpus, opts \\ []) when is_map(corpus) do
    models = Keyword.get(opts, :models, ["cerebras/gpt-oss-120b"])
    prompt_budget_mode = Keyword.get(opts, :prompt_budget_mode, "8k")

    for scenario <- corpus.scenarios,
        model <- models do
      behavior = Map.merge(corpus.default_behavior, scenario.behavior || %{})
      turns = scenario.turns

      %{
        id: "#{corpus.id}:#{scenario.id}:#{model}",
        evaluation_kind: "corpus",
        corpus_id: corpus.id,
        corpus_track: corpus.track,
        scenario_id: scenario.id,
        labels: scenario.labels,
        provenance: scenario.provenance,
        expectations: scenario.expectations,
        behavior_mode:
          "#{corpus.track}:#{behavior.workflow_contract}:#{behavior.assistant_profile}",
        workflow_contract: behavior.workflow_contract,
        assistant_profile: assistant_profile_mode(behavior.assistant_profile),
        expertise_mode: behavior.assistant_profile,
        model: model,
        prompt_budget_mode: prompt_budget_mode,
        turns: turns,
        prompt_count: length(turns),
        max_provider_requests: max_provider_requests(behavior.workflow_contract),
        planned_chat_sessions: 1,
        seed_messages: [],
        seed_message_count: 0,
        seed_turn_count: 0,
        seed_token_estimate: 0
      }
    end
  end

  def safe_summary(corpus) when is_map(corpus) do
    %{
      id: corpus.id,
      version: corpus.version,
      track: corpus.track,
      scenario_count: length(corpus.scenarios),
      default_workflow_contract: corpus.default_behavior.workflow_contract,
      default_assistant_profile: corpus.default_behavior.assistant_profile
    }
  end

  defp scenarios(scenarios) when is_list(scenarios) and scenarios != [] do
    scenarios =
      scenarios
      |> Enum.take(@max_scenarios)
      |> Enum.map(&scenario/1)

    case Enum.find(scenarios, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(scenarios, fn {:ok, scenario} -> scenario end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp scenarios(_scenarios), do: {:error, :invalid_corpus_scenarios}

  defp scenario(%{} = source) do
    with :ok <- reject_unsafe_keys(source),
         {:ok, id} <- required_string(source, "id"),
         {:ok, turns} <- turns(source["turns"]),
         {:ok, scenario_behavior} <- optional_behavior(source["behavior"]) do
      {:ok,
       %{
         id: id,
         labels: string_list(source["labels"]),
         turns: turns,
         behavior: scenario_behavior,
         expectations: expectations(source["expectations"]),
         provenance: provenance(source["provenance"])
       }}
    end
  end

  defp scenario(_source), do: {:error, :invalid_corpus_scenario}

  defp turns(turns) when is_list(turns) and turns != [] and length(turns) <= @max_turns do
    normalized =
      turns
      |> Enum.map(fn
        turn when is_binary(turn) ->
          turn = String.trim(turn)

          cond do
            turn == "" -> {:error, :blank_corpus_turn}
            String.length(turn) > @max_turn_characters -> {:error, :oversized_corpus_turn}
            true -> {:ok, turn}
          end

        _turn ->
          {:error, :invalid_corpus_turn}
      end)

    case Enum.find(normalized, &match?({:error, _reason}, &1)) do
      nil -> {:ok, Enum.map(normalized, fn {:ok, turn} -> turn end)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp turns(_turns), do: {:error, :invalid_corpus_turns}

  defp behavior(%{} = source) do
    with :ok <- reject_unsafe_keys(source) do
      workflow_contract = string(source["workflow_contract"]) || "planned_answer"
      assistant_profile = string(source["assistant_profile"]) || "tenant"

      if workflow_contract in ["direct_answer", "planned_answer", "planned_tool_answer"] and
           assistant_profile in ["none", "tenant", "hardware_store_niche"] do
        {:ok,
         %{
           workflow_contract: workflow_contract,
           assistant_profile: assistant_profile
         }}
      else
        {:error, :invalid_corpus_behavior}
      end
    end
  end

  defp behavior(_source), do: {:error, :invalid_corpus_behavior}

  defp optional_behavior(nil), do: {:ok, nil}

  defp optional_behavior(%{} = source) do
    behavior(source)
  end

  defp optional_behavior(_source), do: {:error, :invalid_corpus_behavior}

  defp expectations(%{} = source) do
    %{
      "catalog_fit" => string(source["catalog_fit"]) || "unknown",
      "selected_cards" => string(source["selected_cards"]) || "optional",
      "forbidden_visible_identifiers" =>
        string_list(source["forbidden_visible_identifiers"]) ||
          ["external_id", "sku", "citation_key"],
      "price_comparison" => map(source["price_comparison"]),
      "primary_intent" => string(source["primary_intent"])
    }
  end

  defp expectations(_source) do
    %{
      "catalog_fit" => "unknown",
      "selected_cards" => "optional",
      "forbidden_visible_identifiers" => ["external_id", "sku", "citation_key"],
      "price_comparison" => %{},
      "primary_intent" => nil
    }
  end

  defp provenance(%{} = source) do
    source
    |> Map.take(["source", "environment", "session_id", "turn_id", "trace_id", "note"])
    |> Map.new(fn {key, value} -> {key, safe_string_or_nil(value)} end)
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
    |> Map.new()
  end

  defp provenance(_source), do: %{}

  defp reject_unsafe_keys(value), do: reject_unsafe_keys(value, [])

  defp reject_unsafe_keys(%{} = map, path) do
    Enum.reduce_while(map, :ok, fn {key, value}, :ok ->
      key = to_string(key)

      cond do
        MapSet.member?(@unsafe_keys, key) ->
          {:halt, {:error, {:unsafe_corpus_field, Enum.reverse([key | path])}}}

        true ->
          case reject_unsafe_keys(value, [key | path]) do
            :ok -> {:cont, :ok}
            {:error, reason} -> {:halt, {:error, reason}}
          end
      end
    end)
  end

  defp reject_unsafe_keys(values, path) when is_list(values) do
    Enum.reduce_while(values, :ok, fn value, :ok ->
      case reject_unsafe_keys(value, path) do
        :ok -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp reject_unsafe_keys(_value, _path), do: :ok

  defp required_string(source, key) do
    case string(source[key]) do
      nil -> {:error, {:missing_corpus_field, key}}
      value -> {:ok, value}
    end
  end

  defp string(value) when is_binary(value) do
    value
    |> String.trim()
    |> case do
      "" -> nil
      value -> value
    end
  end

  defp string(_value), do: nil

  defp safe_string_or_nil(value) do
    case string(value) do
      nil -> nil
      value -> String.slice(value, 0, 160)
    end
  end

  defp string_list(values) when is_list(values) do
    values
    |> Enum.filter(&is_binary/1)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> Enum.take(20)
  end

  defp string_list(_values), do: []

  defp map(%{} = value), do: value
  defp map(_value), do: %{}

  defp integer(value, _default) when is_integer(value), do: value
  defp integer(_value, default), do: default

  defp assistant_profile_mode("none"), do: :none
  defp assistant_profile_mode("hardware_store_niche"), do: :hardware_store_niche
  defp assistant_profile_mode(_mode), do: :tenant

  defp max_provider_requests("planned_answer"), do: 2
  defp max_provider_requests("planned_tool_answer"), do: 2
  defp max_provider_requests(_workflow_contract), do: 1
end
