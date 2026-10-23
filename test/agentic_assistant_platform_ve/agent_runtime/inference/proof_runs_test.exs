defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRunsTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Accounts, AgentRuntime}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Admission, Run}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Allowances,
    Connections,
    Dispatch,
    ProfileProof,
    ProofRuns,
    ProviderConnection,
    Router,
    Settlement
  }

  defmodule CompletedClient do
    def stream(_, _, opts) do
      permit = Keyword.fetch!(opts, :dispatch_permit)
      {:ok, _} = Router.start(permit, Keyword.fetch!(opts, :lease), "synthetic proof wire")

      {:ok,
       [
         ReqLLM.StreamEvent.new(:text_delta, "OK"),
         ReqLLM.StreamEvent.new(:finish, %{finish_reason: :stop}, %{
           provider_meta: %{"status" => "completed"}
         })
       ], fn outcome -> Settlement.close(permit, outcome) end}
    end
  end

  test "native completed inference closes before proof promotion", f do
    {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")
    {:ok, lease} = Admission.claim(f.scope, run.id)

    assert {:ok, "completed"} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.ProofRunner.run(lease,
               client: CompletedClient
             )

    current = Repo.get!(ProviderConnection, f.connection.id)
    assert ProfileProof.valid?(current, "storefront")
    assert current.proofs["storefront"]["evidence"] == "completed_requested_profile"
  end

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    scope = scope_fixture()

    {:ok, ref} =
      Connections.owner_session(Accounts.generate_user_session_token(operator_fixture()))

    {:ok, public} =
      Connections.put_api_key(ref, {:tenant, scope.tenant_id}, :openai, "PRIVATE-PROOF")

    selection = %{"model" => "synthetic-proof", "reasoning" => "low", "context_window" => 16_384}

    connection =
      Repo.get!(ProviderConnection, public.id)
      |> Ecto.Changeset.change(selections: %{"storefront" => selection}, status: "pending_proof")
      |> Repo.update!()

    %{ref: ref, scope: {:tenant, scope.tenant_id}, tenant_scope: scope, connection: connection}
  end

  test "only the bound owner proof run can admit a pending exact profile", f do
    assert {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")
    assert run.purpose == "proof"
    assert run.chat_session_id == nil
    assert {:ok, duplicate} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")
    assert duplicate.id == run.id
    assert {:ok, lease} = Admission.claim(f.scope, run.id)
    assert {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    assert permit.connection_id == f.connection.id
    assert {:error, :proof_incomplete} = ProofRuns.promote(lease)
    assert {:ok, _} = Router.start(permit, lease, "proof-wire")
    assert {:error, :proof_incomplete} = ProofRuns.promote(lease)
    assert {:ok, _} = Settlement.close(permit, :completed)
    assert {:ok, _} = ProofRuns.promote(lease)
    assert ProfileProof.valid?(Repo.get!(ProviderConnection, f.connection.id), "storefront")
    assert Repo.get!(Dispatch, permit.id).status == "finished"
  end

  test "ordinary chat has no pending-proof bypass", f do
    session = chat_session_fixture(f.tenant_scope)

    {:ok, run} =
      AgentRuntime.enqueue(f.scope, %{profile: "storefront", chat_session_id: session.id})

    {:ok, lease} = Admission.claim(f.scope, run.id)

    assert {:error, :provider_unverified} =
             Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
  end

  test "owner logout invalidates dispatch and promotion", f do
    {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")
    {:ok, lease} = Admission.claim(f.scope, run.id)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})

    Repo.delete_all(
      from(t in AgenticAssistantPlatformVe.Accounts.UserToken, where: t.id == ^f.ref.session_id)
    )

    assert {:error, _} = Router.start(permit, lease, "late")
    assert {:error, _} = ProofRuns.promote(lease)
    refute ProfileProof.valid?(Repo.get!(ProviderConnection, f.connection.id), "storefront")
  end

  test "selection changes without credential rotation invalidate the pending binding", f do
    {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")
    {:ok, lease} = Admission.claim(f.scope, run.id)
    connection = Repo.get!(ProviderConnection, f.connection.id)
    updated = put_in(connection.selections, ["storefront", "reasoning"], "medium")
    connection |> Ecto.Changeset.change(selections: updated) |> Repo.update!()
    assert {:error, _} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    assert {:error, _} = ProofRuns.promote(lease)
    assert Repo.get!(Run, run.id).provider_calls == 0
  end

  test "completed OpenRouter proof can promote while its full unknown financial liability remains",
       f do
    {lease, permit, connection} = fallback_proof!(f)

    assert {:ok, %{status: "unknown", outcome: "completed"}} =
             Settlement.close(permit, :completed)

    assert {:ok, :ok} = ProofRuns.promote(lease)
    assert ProfileProof.valid?(Repo.get!(ProviderConnection, connection.id), "storefront")
    assert {:ok, %{held_micros: 200, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  test "financially ineligible unknown dispatch never promotes", f do
    {lease, permit, connection} = fallback_proof!(f)
    assert {:ok, %{outcome: "ineligible"}} = Settlement.observe(permit, "unsafe identity", nil)

    assert {:ok, %{status: "unknown", outcome: "ineligible"}} =
             Settlement.close(permit, :completed)

    assert {:error, :proof_incomplete} = ProofRuns.promote(lease)
    refute ProfileProof.valid?(Repo.get!(ProviderConnection, connection.id), "storefront")
    assert {:ok, %{held_micros: 200, spent_micros: 0}} = Allowances.status(f.ref, f.scope)
  end

  defp fallback_proof!(f) do
    old = Application.get_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{})

    on_exit(fn ->
      Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, old)
    end)

    Application.put_env(:agentic_assistant_platform_ve, :qualified_openrouter_pricing, %{
      "synthetic/model" => %{
        provider: "synthetic-provider",
        valid_until: ~U[2099-01-01 00:00:00Z],
        prompt_usd_per_million: "1",
        completion_usd_per_million: "1",
        request_usd: "0",
        max_input_tokens: 16_384,
        max_tokens: 100,
        charged_output_bound: 100,
        input_bound: "twice_wire_bytes_plus_1024",
        all_billable_dimensions: "text_only_qualified"
      }
    })

    {:ok, public} = Connections.put_api_key(f.ref, f.scope, :openrouter, "PRIVATE-OR-PROOF")
    connection = Repo.get!(ProviderConnection, public.id)
    selection = %{"model" => "synthetic/model", "reasoning" => "low", "context_window" => 16_384}

    connection
    |> Ecto.Changeset.change(selections: %{"storefront" => selection})
    |> Repo.update!()

    {:ok, _} = Allowances.configure(f.ref, f.scope, true)
    {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, connection.id, "storefront")
    {:ok, lease} = Admission.claim(f.scope, run.id)
    {:ok, permit} = Router.prepare(lease, %{input_tokens: 100, max_tokens: 100})
    {:ok, _} = Router.start(permit, lease, "synthetic fallback proof")
    {lease, permit, connection}
  end
end
