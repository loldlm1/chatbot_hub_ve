defmodule AgenticAssistantPlatformVe.AgentRuntime.Admin.ChildHostTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, AdminFixtures, Run}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.ChildHost
  alias BeamWeaver.Agent.Subagent.Host.Proposal

  setup do
    previous = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime)
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, previous)
    end)

    scope = scope_fixture()
    fixture = AdminFixtures.enqueue({:tenant, scope.tenant_id})
    {:ok, lease} = Admission.claim({:tenant, scope.tenant_id}, fixture.run.id)
    Map.put(fixture, :lease, lease)
  end

  test "native host replay reuses the same read-only child and shared root budget", f do
    runtime = %BeamWeaver.Graph.Runtime{
      context: %{lease: f.lease},
      task_id: "native-task",
      step: 1
    }

    proposal = %Proposal{
      type: "read_only",
      task: "Read authorized product facts",
      mode: :foreground,
      correlation_id: "call-child"
    }

    host = struct(ChildHost)
    assert {:ok, first} = ChildHost.admit_child(host, proposal, runtime)
    assert {:ok, ^first} = ChildHost.admit_child(host, proposal, runtime)
    assert Repo.get!(Run, f.run.id).child_count == 1
    child = Repo.get!(Run, first.id)
    assert child.parent_id == f.run.id and child.admin_session_id == f.session.id
    assert {:ok, child_lease} = Admission.claim({:tenant, f.session.tenant_id}, child.id)
    child_runtime = %{runtime | context: %{lease: child_lease}}
    assert {:error, :child_unavailable} = ChildHost.admit_child(host, proposal, child_runtime)
    changed = %{proposal | task: "Changed replay arguments"}
    assert {:error, :child_unavailable} = ChildHost.admit_child(host, changed, runtime)
    assert {:ok, _} = ChildHost.admit_child(host, %{proposal | correlation_id: "second"}, runtime)

    assert {:error, :child_unavailable} =
             ChildHost.admit_child(host, %{proposal | correlation_id: "third"}, runtime)

    assert {:error, :child_unavailable} =
             ChildHost.admit_child(host, %{proposal | type: "writer"}, runtime)

    assert Repo.get!(Run, f.run.id).child_count == 2
  end
end
