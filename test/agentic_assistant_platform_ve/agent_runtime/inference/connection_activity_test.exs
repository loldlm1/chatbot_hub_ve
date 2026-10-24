defmodule AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionActivityTest do
  use AgenticAssistantPlatformVe.DataCase, async: false
  alias AgenticAssistantPlatformVe.{Accounts, Repo}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    ConnectionActivity,
    Connections,
    ProfileProof,
    ProofRuns,
    ProviderConnection
  }

  alias AgenticAssistantPlatformVe.Workers.ProviderCatalogWorker

  setup do
    old = Application.get_env(:agentic_assistant_platform_ve, :agent_runtime, [])
    Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, enabled: true)
    on_exit(fn -> Application.put_env(:agentic_assistant_platform_ve, :agent_runtime, old) end)
    owner = operator_fixture()
    {:ok, ref} = Connections.owner_session(Accounts.generate_user_session_token(owner))
    tenant = tenant_fixture()
    scope = {:tenant, tenant.id}
    {:ok, c} = Connections.put_api_key(ref, scope, :openai, "PRIVATE-ACTIVITY")
    selection = %{"model" => "exact", "reasoning" => "low", "context_window" => 32000}

    c =
      Repo.get!(ProviderConnection, c.id)
      |> Ecto.Changeset.change(selections: %{"storefront" => selection})
      |> Repo.update!()

    %{owner: owner, ref: ref, scope: scope, connection: c}
  end

  test "discovery progress is current scoped session metadata and never provider errors", f do
    {:ok, job} = ProviderCatalogWorker.enqueue(f.ref, f.connection)

    assert {:ok, %{connections: [row], pending?: true}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.discovery == :queued

    Repo.update!(
      Ecto.Changeset.change(job,
        state: "discarded",
        errors: [%{"error" => "PRIVATE-PROVIDER-ERROR"}]
      )
    )

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.discovery == :unavailable
    refute inspect(row) =~ "PRIVATE"
    {:ok, other} = Connections.owner_session(Accounts.generate_user_session_token(f.owner))
    assert {:ok, %{connections: [row]}} = ConnectionActivity.snapshot(other, f.scope)
    assert row.activity.discovery == :idle
    other_tenant = tenant_fixture()

    assert {:ok, %{connections: []}} =
             ConnectionActivity.snapshot(f.ref, {:tenant, other_tenant.id})

    {:ok, _} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-ROTATED")
    assert {:ok, %{connections: [row]}} = ConnectionActivity.snapshot(f.ref, f.scope)
    assert row.activity.discovery == :idle
    Accounts.disable_user(f.owner)
    assert {:error, :unauthorized} = ConnectionActivity.snapshot(f.ref, f.scope)
  end

  test "proof progress binds exact selection, owner session, version and unexpired initiation",
       f do
    {:ok, run} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")

    assert {:ok, %{connections: [row], pending?: true}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.proofs["storefront"] == :queued
    {:ok, other} = Connections.owner_session(Accounts.generate_user_session_token(f.owner))

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(other, f.scope)

    assert row.activity.proofs["storefront"] == :unverified
    original = f.connection.selections
    changed = put_in(original, ["storefront", "reasoning"], "medium")
    Repo.update!(Ecto.Changeset.change(f.connection, selections: changed))

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.proofs["storefront"] == :unverified
    Repo.update!(Ecto.Changeset.change(Repo.reload!(f.connection), selections: original))

    Repo.update_all(from(b in ProofRuns.Binding, where: b.run_id == ^run.id),
      set: [expires_at: DateTime.add(DateTime.utc_now(), -1)]
    )

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.proofs["storefront"] == :unverified

    proof = %{
      "completed" => true,
      "auth_version" => f.connection.auth_version,
      "selection_digest" =>
        Base.encode16(ProfileProof.digest(original["storefront"]), case: :lower)
    }

    Repo.update!(
      Ecto.Changeset.change(f.connection, proofs: %{"storefront" => proof}, status: "ready")
    )

    Repo.update!(Ecto.Changeset.change(run, status: "completed"))

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(other, f.scope)

    assert row.activity.proofs["storefront"] == :verified
  end

  test "a new explicit verification remains visible while an earlier exact proof is valid", f do
    selection = f.connection.selections["storefront"]

    proof = %{
      "completed" => true,
      "auth_version" => f.connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    Repo.update!(
      Ecto.Changeset.change(f.connection, proofs: %{"storefront" => proof}, status: "ready")
    )

    {:ok, _} = ProofRuns.enqueue(f.ref, f.scope, f.connection.id, "storefront")

    assert {:ok, %{connections: [row], pending?: true}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.proofs["storefront"] == :queued
    assert row.activity.availability == :ready
  end

  test "OAuth progress stops when the captured registration changes", f do
    {:ok, _} = Connections.begin_oauth(f.ref, f.scope, "http://127.0.0.1:1455/auth/callback")
    assert {:ok, %{oauth: :pending, pending?: true}} = ConnectionActivity.snapshot(f.ref, f.scope)
    {:ok, _} = Connections.put_api_key(f.ref, f.scope, :openai, "PRIVATE-NEW")

    assert {:ok, %{oauth: :unavailable, pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)
  end

  test "saving an unchanged exact choice retains its completed current proof", f do
    selection = f.connection.selections["storefront"]

    proof = %{
      "completed" => true,
      "auth_version" => f.connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    model = %{
      "slug" => "exact",
      "supports_tools" => true,
      "reasoning_efforts" => ["low"],
      "context_window" => 32000
    }

    Repo.update!(
      Ecto.Changeset.change(f.connection,
        catalog: %{"models" => [model]},
        proofs: %{"storefront" => proof},
        status: "ready"
      )
    )

    assert {:ok, current} =
             AgenticAssistantPlatformVe.AgentRuntime.Inference.ConnectionProfiles.select(
               f.ref,
               f.scope,
               f.connection.id,
               "storefront",
               "exact",
               "low"
             )

    assert ProfileProof.valid?(current, "storefront")
  end

  test "an initial unbound OAuth attempt cannot follow a new registration", f do
    tenant = tenant_fixture()
    scope = {:tenant, tenant.id}
    {:ok, _} = Connections.begin_oauth(f.ref, scope, "http://127.0.0.1:1455/auth/callback")
    assert {:ok, %{oauth: :pending, pending?: true}} = ConnectionActivity.snapshot(f.ref, scope)
    {:ok, _} = Connections.put_api_key(f.ref, scope, :openai, "PRIVATE-NEW")

    assert {:ok, %{oauth: :unavailable, pending?: false}} =
             ConnectionActivity.snapshot(f.ref, scope)
  end

  test "expired UTC credentials are unavailable independently of historical proof", f do
    selection = f.connection.selections["storefront"]

    proof = %{
      "completed" => true,
      "auth_version" => f.connection.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    Repo.update!(
      Ecto.Changeset.change(f.connection,
        auth_mode: "oauth",
        status: "ready",
        expires_at: DateTime.utc_now() |> DateTime.add(-1) |> DateTime.truncate(:second),
        proofs: %{"storefront" => proof}
      )
    )

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.proofs["storefront"] == :verified
    assert row.activity.availability == :expired
  end

  test "refresh progress is bound to initiating session and actual completed credential version",
       f do
    c = Repo.update!(Ecto.Changeset.change(f.connection, auth_mode: "oauth"))

    {:ok, job} =
      AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker.enqueue(
        f.ref,
        f.scope,
        c.id,
        c.auth_version
      )

    assert {:ok, %{connections: [row], pending?: true}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.refresh == :queued
    {:ok, other} = Connections.owner_session(Accounts.generate_user_session_token(f.owner))

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(other, f.scope)

    assert row.activity.refresh == :idle
    Repo.update!(Ecto.Changeset.change(job, state: "executing"))
    assert {:ok, %{connections: [row]}} = ConnectionActivity.snapshot(f.ref, f.scope)
    assert row.activity.refresh == :running
    c = Repo.update!(Ecto.Changeset.change(c, auth_version: c.auth_version + 1))

    Repo.update!(
      Ecto.Changeset.change(Repo.reload!(job),
        state: "executing",
        meta: %{"completed_version" => c.auth_version}
      )
    )

    assert {:ok, %{connections: [row], pending?: true}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.refresh == :running
    Repo.update!(Ecto.Changeset.change(Repo.reload!(job), state: "completed"))

    assert {:ok, %{connections: [row], pending?: false}} =
             ConnectionActivity.snapshot(f.ref, f.scope)

    assert row.activity.refresh == :completed
    Repo.update!(Ecto.Changeset.change(c, auth_version: c.auth_version + 1))
    assert {:ok, %{connections: [row]}} = ConnectionActivity.snapshot(f.ref, f.scope)
    assert row.activity.refresh == :idle
  end

  test "an expired refresh lease requires reconnection rather than endless refreshing", f do
    Repo.update!(
      Ecto.Changeset.change(f.connection,
        auth_mode: "oauth",
        refresh_lease: Ecto.UUID.generate(),
        refresh_until: DateTime.add(DateTime.utc_now(), -1)
      )
    )

    assert {:ok, %{connections: [row]}} = ConnectionActivity.snapshot(f.ref, f.scope)
    assert row.activity.availability == :reauthorization
  end
end
