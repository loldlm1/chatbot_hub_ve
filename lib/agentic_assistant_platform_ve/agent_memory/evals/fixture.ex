defmodule AgenticAssistantPlatformVe.AgentMemory.Evals.Fixture do
  @moduledoc false

  @required_case_keys ~w(id title category messages expectations)
  @required_message_keys ~w(sequence role content_redacted)
  @required_expectation_keys ~w(context_layers current_intent)
  @fixture_root Path.expand("test/support/fixtures/agent_memory")

  # sobelow_skip ["Traversal.FileModule"]
  def load_file!(path) when is_binary(path) do
    path
    |> fixture_path!()
    |> File.read!()
    |> Jason.decode!()
    |> validate!()
  end

  def validate!(%{"version" => version, "cases" => cases} = fixture)
      when is_binary(version) and is_list(cases) do
    Enum.each(cases, &validate_case!/1)
    fixture
  end

  def validate!(_fixture) do
    raise ArgumentError, "agent memory fixture must include version and cases"
  end

  def case_by_id!(%{"cases" => cases}, case_id) when is_binary(case_id) do
    Enum.find(cases, &(&1["id"] == case_id)) ||
      raise ArgumentError, "agent memory fixture case not found: #{case_id}"
  end

  defp validate_case!(%{} = eval_case) do
    require_keys!(eval_case, @required_case_keys, "case")
    validate_messages!(eval_case["messages"], eval_case["id"])
    validate_expectations!(eval_case["expectations"], eval_case["id"])
  end

  defp validate_case!(_case), do: raise(ArgumentError, "fixture case must be a map")

  defp validate_messages!(messages, case_id) when is_list(messages) and messages != [] do
    Enum.each(messages, fn message ->
      require_keys!(message, @required_message_keys, "message in #{case_id}")

      unless message["role"] in ["user", "assistant", "system"] do
        raise ArgumentError, "invalid message role in #{case_id}: #{inspect(message["role"])}"
      end

      unless is_integer(message["sequence"]) and message["sequence"] > 0 do
        raise ArgumentError, "message sequence must be positive in #{case_id}"
      end

      unless is_binary(message["content_redacted"]) and
               String.trim(message["content_redacted"]) != "" do
        raise ArgumentError, "message content_redacted is required in #{case_id}"
      end
    end)
  end

  defp validate_messages!(_messages, case_id) do
    raise ArgumentError, "fixture case #{case_id} must include messages"
  end

  defp validate_expectations!(%{} = expectations, case_id) do
    require_keys!(expectations, @required_expectation_keys, "expectations in #{case_id}")

    unless is_list(expectations["context_layers"]) and expectations["context_layers"] != [] do
      raise ArgumentError, "expectations.context_layers is required in #{case_id}"
    end
  end

  defp validate_expectations!(_expectations, case_id) do
    raise ArgumentError, "fixture case #{case_id} must include expectations"
  end

  defp require_keys!(map, keys, label) when is_map(map) do
    missing = Enum.reject(keys, &Map.has_key?(map, &1))

    if missing != [] do
      raise ArgumentError, "#{label} missing required keys: #{Enum.join(missing, ", ")}"
    end
  end

  defp fixture_path!(path) do
    expanded = Path.expand(path)

    if Path.dirname(expanded) == @fixture_root do
      expanded
    else
      raise ArgumentError, "agent memory fixture path is outside the fixture directory"
    end
  end
end
