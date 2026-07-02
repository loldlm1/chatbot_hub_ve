defmodule AgenticAssistantPlatformVe.AgenticWorkflows.MemoryPolicyTest do
  use ExUnit.Case, async: true

  alias AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety
  alias AgenticAssistantPlatformVe.AgenticWorkflows.MemoryPolicy

  test "normalizes canonical memory, recent message, and compaction policy" do
    policy = context_policy()

    assert {:ok, summary} =
             MemoryPolicy.normalize(
               policy["agent_memory"],
               policy["recent_messages"],
               policy["compaction"]
             )

    assert summary["agent_memory"]["mode"] == "read_only"
    assert summary["agent_memory"]["write_mode"] == "completed_safe_turn_only"
    assert summary["agent_memory"]["write_executable"] == false
    assert summary["recent_messages"]["source"] == "redacted_recent_messages"
    assert summary["recent_messages"]["store_content"] == false
    assert summary["compaction"]["mode"] == "session_summaries"
    assert "workflow_state" in Enum.map(summary["agent_memory"]["read_layers"], & &1["name"])
    assert ArtifactSafety.safe?(summary)
  end

  test "rejects executable memory writes" do
    policy =
      context_policy()
      |> put_in(["agent_memory", "write_executable"], true)

    assert {:error, issues} =
             MemoryPolicy.normalize(
               policy["agent_memory"],
               policy["recent_messages"],
               policy["compaction"]
             )

    assert_issue(issues, "memory_write_not_executable")
  end

  test "rejects recent message content storage" do
    policy =
      context_policy()
      |> put_in(["recent_messages", "store_content"], true)

    assert {:error, issues} =
             MemoryPolicy.normalize(
               policy["agent_memory"],
               policy["recent_messages"],
               policy["compaction"]
             )

    assert_issue(issues, "invalid_recent_messages_policy")
  end

  test "rejects unsafe memory policy payloads without echoing values" do
    policy =
      context_policy()
      |> put_in(["agent_memory", "read_layers", Access.at(0), "raw_message"], "private")

    assert {:error, issues} =
             MemoryPolicy.normalize(
               policy["agent_memory"],
               policy["recent_messages"],
               policy["compaction"]
             )

    assert_issue(issues, "unsafe_context_policy")
    refute inspect(issues) =~ "private"
  end

  defp assert_issue(issues, code) do
    assert Enum.any?(issues, &(&1.code == code)), "expected #{code}, got: #{inspect(issues)}"
  end

  defp context_policy do
    fixture_json!("planned_tool_answer.sidecar.json")
    |> get_in(["policies", "context"])
  end

  defp fixture_json!(filename) do
    filename
    |> fixture_path()
    |> File.read!()
    |> Jason.decode!()
  end

  defp fixture_path(filename) do
    Path.expand("../../../docs/fixtures/agentic-workflow-builder/#{filename}", __DIR__)
  end
end
