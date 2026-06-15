defmodule AgenticAssistantPlatformVe.AdminOperations.SanitizedExportTest do
  use AgenticAssistantPlatformVe.DataCase, async: true

  alias AgenticAssistantPlatformVe.AdminOperations.SanitizedExport
  alias AgenticAssistantPlatformVe.Chat
  alias AgenticAssistantPlatformVe.Chat.Turn
  alias AgenticAssistantPlatformVe.LLM.Attempt
  alias AgenticAssistantPlatformVe.LLM.Attempts
  alias AgenticAssistantPlatformVe.Repo
  alias AgenticAssistantPlatformVe.Usage.Analytics.Filters
  alias AgenticAssistantPlatformVe.Widget

  test "builds tenant-scoped diagnostic JSON without message or provider content" do
    scope = scope_fixture()
    {:ok, settings} = Widget.get_or_create_settings(scope)

    assert {:ok, _settings} =
             Widget.update_settings(scope, settings, %{live_llm_daily_attempt_limit: 25})

    other_scope = scope_fixture()
    {session, turn, attempt} = failed_attempt_fixture(scope)

    for {kind, export} <- [
          session: SanitizedExport.session(scope, session.public_id),
          turn: SanitizedExport.turn(scope, turn.public_id),
          attempt: SanitizedExport.attempt(scope, attempt.id)
        ] do
      assert {:ok, result} = export
      assert result.kind == Atom.to_string(kind)
      assert result.scope == scope.tenant_public_id
      assert result.row_count <= SanitizedExport.maximum_rows()
      assert byte_size(result.content) <= SanitizedExport.maximum_bytes()
      assert result.filename =~ scope.tenant_public_id
      assert result.filename =~ ".json"

      decoded = Jason.decode!(result.content)
      assert decoded["contract"] == "agentic_assistant_platform_ve_admin_export"
      assert decoded["version"] == 1
      assert decoded["tenant"]["public_id"] == scope.tenant_public_id

      assert decoded["runtime_settings"]["live_llm_daily_attempt_limit"] == 25

      assert decoded["runtime_settings"]["live_llm_daily_attempt_scope"] ==
               "tenant_openrouter_attempts_utc_day_when_live_qa_cap_applies"

      assert decoded["runtime_settings"]["live_llm_daily_attempt_window"] == "utc_day"
      assert decoded["runtime_settings"]["live_llm_daily_attempt_counted_on_generated_day"] == 1

      assert decoded["runtime_settings"]["live_llm_daily_attempt_note"] =~
               "One shopper message can consume multiple LLM attempts"

      refute result.content =~ "EXPORT_PRIVATE_CUSTOMER_MESSAGE"
      refute result.content =~ "EXPORT_PRIVATE_PROVIDER_BODY"
      refute result.content =~ "EXPORT_PRIVATE_REASONING"
      refute result.content =~ "aapv_adm_private_token"
    end

    assert {:ok, attempt_export} = SanitizedExport.attempt(scope, attempt.id)
    attempt_resource = attempt_export.content |> Jason.decode!() |> Map.fetch!("resource")

    assert attempt_resource["attempt"]["reasoning_enabled"] == true
    assert attempt_resource["attempt"]["reasoning_effort"] == "medium"
    assert attempt_resource["attempt"]["reasoning_format"] == "hidden"
    assert attempt_resource["attempt"]["reasoning_exclude"] == true
    assert attempt_resource["attempt"]["reasoning_policy"] == "tenant_phase_reasoning"
    assert attempt_resource["provider_spend"]["attempt_count"] == 1

    assert {:ok, turn_export} = SanitizedExport.turn(scope, turn.public_id)
    turn_resource = turn_export.content |> Jason.decode!() |> Map.fetch!("resource")

    assert turn_resource["context_pressure"]["state"] == "unknown"
    assert turn_resource["provider_spend"]["attempt_count"] == 1

    assert [
             %{
               "failure_category" => "provider_timeout",
               "failure_subcategory" => "provider_timeout",
               "retry_economics" => "route_fallback",
               "retry_decision" => "ordered_route_fallback"
             }
           ] = turn_resource["timeline"]

    assert {:ok, analytics_export} = SanitizedExport.analytics(scope, Filters.default())
    [csv_header | _rows] = String.split(analytics_export.content, "\r\n", trim: true)

    assert csv_header ==
             "\"date\",\"attempts\",\"succeeded\",\"failed\",\"input_tokens\",\"output_tokens\",\"estimated_cost_micros\",\"provider_actual_cost_micros\",\"provider_failures\",\"workflow_failures\",\"recovered_capability_gaps\",\"user_visible_turn_failures\",\"retry_economics_stops\""

    refute analytics_export.content =~ "EXPORT_PRIVATE_CUSTOMER_MESSAGE"

    assert {:error, :not_found} = SanitizedExport.session(other_scope, session.public_id)
    assert {:error, :not_found} = SanitizedExport.turn(other_scope, turn.public_id)
    assert {:error, :not_found} = SanitizedExport.attempt(other_scope, attempt.id)
  end

  test "rejects prohibited keys, values, excessive nesting, rows, bytes, and dates" do
    assert {:error, :prohibited_key} =
             SanitizedExport.encode_document(%{"authorization" => "safe-looking"})

    assert {:error, :prohibited_value} =
             SanitizedExport.encode_document(%{"safe" => "aapv_adm_private_token"})

    nested =
      Enum.reduce(1..(SanitizedExport.maximum_depth() + 1), "leaf", fn index, value ->
        %{"level_#{index}" => value}
      end)

    assert {:error, :nesting_limit_exceeded} = SanitizedExport.encode_document(nested)

    rows = Enum.map(1..(SanitizedExport.maximum_rows() + 1), &%{"id" => &1})
    assert {:error, :row_limit_exceeded} = SanitizedExport.encode_document(%{"rows" => rows})

    large_map =
      Map.new(1..100, fn index ->
        {"field_#{index}", String.duplicate("x", 2_000)}
      end)

    assert {:error, :byte_limit_exceeded} =
             SanitizedExport.encode_document(%{"left" => large_map, "right" => large_map})

    scope = scope_fixture()
    filters = %{Filters.default() | date_from: ~D[2026-01-01], date_to: ~D[2026-06-07]}
    assert {:error, :date_limit_exceeded} = SanitizedExport.analytics(scope, filters)
  end

  test "exports runtime, workflow, provider, and visible turn failure counts separately" do
    scope = scope_fixture()
    {session, turn, _attempt} = runtime_worker_failed_turn_fixture(scope)

    assert {:ok, session_export} = SanitizedExport.session(scope, session.public_id)
    session_summary = session_export.content |> Jason.decode!() |> get_in(["resource", "summary"])

    assert session_summary["provider_attempt_failures"] == 0
    assert session_summary["failed_attempts"] == 0
    assert session_summary["runtime_worker_failures"] == 1
    assert session_summary["user_visible_turn_failures"] == 1
    assert session_summary["outcome_reason"] == "runtime_worker_crash"

    assert {:ok, turn_export} = SanitizedExport.turn(scope, turn.public_id)
    turn_summary = turn_export.content |> Jason.decode!() |> get_in(["resource", "summary"])

    assert turn_summary["provider_attempt_failures"] == 0
    assert turn_summary["failed_attempts"] == 0
    assert turn_summary["runtime_worker_failures"] == 1
    assert turn_summary["user_visible_turn_failures"] == 1
    assert turn_summary["outcome_reason"] == "runtime_worker_crash"

    refute session_export.content =~ "EXPORT_RUNTIME_PRIVATE"
    refute turn_export.content =~ "EXPORT_RUNTIME_PRIVATE"
  end

  test "escapes CSV formula cells and enforces row caps" do
    assert {:ok, csv, 4} =
             SanitizedExport.encode_csv(
               ["label"],
               [
                 %{"label" => "=SUM(1,1)"},
                 %{"label" => "+cmd"},
                 %{"label" => "-10"},
                 %{"label" => "@formula"}
               ]
             )

    assert csv =~ "\"'=SUM(1,1)\""
    assert csv =~ "\"'+cmd\""
    assert csv =~ "\"'-10\""
    assert csv =~ "\"'@formula\""

    rows =
      Enum.map(1..(SanitizedExport.maximum_rows() + 1), fn index ->
        %{"label" => index}
      end)

    assert {:error, :row_limit_exceeded} = SanitizedExport.encode_csv(["label"], rows)
  end

  defp failed_attempt_fixture(scope) do
    session =
      chat_session_fixture(scope,
        metadata: %{
          "private" => "EXPORT_PRIVATE_CUSTOMER_MESSAGE",
          "token" => "aapv_adm_private_token"
        }
      )

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "EXPORT_PRIVATE_CUSTOMER_MESSAGE",
               client_turn_id: "sanitized-export-#{System.unique_integer([:positive])}",
               enqueue?: false
             )

    assert {:ok, started} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "export-model",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "sanitized export"),
               input_message_count: 2,
               metadata: %{
                 "workflow_phase" => "answer",
                 "route_id" => "openrouter:preferred",
                 "provider_elapsed_ms" => 120,
                 "failure_category" => "provider_timeout",
                 "failure_subcategory" => "provider_timeout",
                 "retry_economics" => "route_fallback",
                 "response_retry_decision" => "ordered_route_fallback",
                 "reasoning_enabled" => true,
                 "reasoning_effort" => "medium",
                 "reasoning_format" => "hidden",
                 "reasoning_exclude" => true,
                 "reasoning_policy" => "tenant_phase_reasoning",
                 "hidden_reasoning" => "EXPORT_PRIVATE_REASONING",
                 "reasoning" => %{"content" => "EXPORT_PRIVATE_REASONING"}
               }
             })

    attempt =
      started
      |> Attempt.update_changeset(%{
        status: "failed",
        error_type: "timeout",
        error_message: "EXPORT_PRIVATE_PROVIDER_BODY",
        latency_ms: 150,
        input_tokens: 20,
        output_tokens: 0,
        estimated_cost_micros: 5
      })
      |> Repo.update!()

    {session, turn, attempt}
  end

  defp runtime_worker_failed_turn_fixture(scope) do
    session = chat_session_fixture(scope)

    assert {:ok, %{turn: turn}} =
             Chat.start_widget_turn(scope, session.public_id, "EXPORT_RUNTIME_PRIVATE_MESSAGE",
               client_turn_id: "sanitized-export-runtime-#{System.unique_integer([:positive])}"
             )

    assert {:ok, started_attempt} =
             Attempts.create_started(scope, %{
               chat_session_id: session.id,
               user_message_id: turn.user_message_id,
               provider: "openrouter",
               model: "export-runtime-model",
               attempt_number: 1,
               input_hash: :crypto.hash(:sha256, "sanitized export runtime"),
               input_message_count: 2,
               metadata: %{"workflow_phase" => "planner"}
             })

    attempt =
      started_attempt
      |> Attempt.update_changeset(%{
        status: "succeeded",
        latency_ms: 100,
        input_tokens: 10,
        output_tokens: 3,
        estimated_cost_micros: 4
      })
      |> Repo.update!()

    now = DateTime.utc_now(:second)

    turn =
      turn
      |> Turn.update_changeset(%{
        status: "failed",
        public_status: "failed",
        completed_at: now,
        error_type: "provider_unavailable",
        error_message: "EXPORT_RUNTIME_PRIVATE_ERROR",
        metadata: %{"failure_category" => "runtime_worker_crash"}
      })
      |> Repo.update!()

    from(job in Oban.Job,
      where:
        fragment("?->>?", job.args, ^"chat_turn_id") == ^Integer.to_string(turn.id) and
          job.worker == ^"AgenticAssistantPlatformVe.Chat.Workers.TurnWorker"
    )
    |> Repo.update_all(
      set: [
        state: "discarded",
        attempt: 1,
        attempted_at: now,
        errors: [
          %{
            "at" => DateTime.to_iso8601(now),
            "attempt" => 1,
            "error" => "** (CaseClauseError) no case clause matching: EXPORT_RUNTIME_PRIVATE"
          }
        ]
      ]
    )

    {session, turn, attempt}
  end
end
