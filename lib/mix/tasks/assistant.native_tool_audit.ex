defmodule Mix.Tasks.Assistant.NativeToolAudit do
  use Mix.Task

  import Ecto.Query

  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.Repo

  @shortdoc "Prints a compact sanitized audit of recent native tool attempts"
  @requirements ["app.start"]

  @impl true
  def run(args) do
    {opts, _argv, _invalid} =
      OptionParser.parse(args,
        strict: [
          limit: :integer,
          session_id: :string
        ]
      )

    attempts =
      opts
      |> query()
      |> Repo.all()

    Enum.each(attempts, &print_attempt/1)
  end

  defp query(opts) do
    limit = opts |> Keyword.get(:limit, 12) |> clamp_limit()
    session_id = Keyword.get(opts, :session_id)

    Attempt
    |> maybe_filter_session(session_id)
    |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
    |> limit(^limit)
  end

  defp maybe_filter_session(query, session_id) when is_binary(session_id) and session_id != "" do
    where(
      query,
      [attempt],
      fragment("?->>?", attempt.metadata, "session_public_id") == ^session_id
    )
  end

  defp maybe_filter_session(query, _session_id), do: query

  defp print_attempt(%Attempt{} = attempt) do
    metadata = attempt.metadata || %{}

    [
      "id=#{attempt.id}",
      "phase=#{value(metadata["workflow_phase"])}",
      "status=#{attempt.status}",
      "provider=#{value(attempt.provider)}",
      "model=#{value(attempt.model)}",
      "native=#{value(metadata["native_tool_orchestration"])}",
      "round=#{value(metadata["native_tool_round"])}",
      "tools=#{value(metadata["native_tool_names"])}",
      "tool_status=#{value(metadata["native_tool_status"])}",
      "response_format=#{value(metadata["response_format_sent"])}",
      "structured_outputs=#{value(metadata["structured_outputs_sent"])}",
      "tool_choice=#{value(metadata["tool_choice_value"])}",
      "tokens=#{value(attempt.input_tokens || 0)}/#{value(attempt.output_tokens || 0)}",
      "error=#{value(attempt.error_type)}",
      "contract=#{value(metadata["contract_failure"])}"
    ]
    |> Enum.join(" ")
    |> Mix.shell().info()
  end

  defp clamp_limit(value) when is_integer(value), do: value |> max(1) |> min(50)
  defp clamp_limit(_value), do: 12

  defp value(nil), do: "-"
  defp value(""), do: "-"
  defp value(value) when is_list(value), do: Enum.join(value, ",")
  defp value(value), do: to_string(value)
end
