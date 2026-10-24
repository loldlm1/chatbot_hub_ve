defmodule AgenticAssistantPlatformVe.Workers.ProviderRefreshWorkerTest do
  use AgenticAssistantPlatformVe.DataCase, async: true
  alias AgenticAssistantPlatformVe.{Accounts, Repo, Tenants}
  alias AgenticAssistantPlatformVe.AgentRuntime.{Run, Scope}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Connections,
    ProviderConnection,
    ProfileProof
  }

  alias AgenticAssistantPlatformVe.Workers.ProviderRefreshWorker

  defmodule Client do
    def refresh(_) do
      Process.put(:refresh_calls, Process.get(:refresh_calls, 0) + 1)
      if callback = Process.get(:refresh_callback), do: callback.()

      Process.get(
        :refresh_result,
        {:ok,
         %{
           "access_token" => "NEW-PRIVATE",
           "refresh_token" => "ROTATED-PRIVATE",
           "token_type" => "Bearer",
           "expires_in" => 3600
         }}
      )
    end
  end

  setup do
    owner = operator_fixture()
    token = Accounts.generate_user_session_token(owner)
    {:ok, ref} = Connections.owner_session(token)
    tenant = tenant_fixture()
    scope = {:tenant, tenant.id}
    {:ok, public} = Connections.put_api_key(ref, scope, :openai, "OLD-PRIVATE")
    selection = %{"model" => "exact", "reasoning" => "low", "context_window" => 32000}

    proof = %{
      "completed" => true,
      "auth_version" => public.auth_version,
      "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
    }

    credentials = %{
      "access_token" => "OLD-PRIVATE",
      "refresh_token" => "REFRESH-PRIVATE",
      "client_id" => "oaiapp_test",
      "subject" => "subject",
      "scope" => "resource.invoke chatgpt.tokens.use.direct"
    }

    c =
      Repo.get!(ProviderConnection, public.id)
      |> Ecto.Changeset.change(
        auth_mode: "oauth",
        status: "ready",
        encrypted_credentials: Jason.encode!(credentials),
        expires_at: DateTime.add(DateTime.utc_now(:second), -1),
        selections: %{"storefront" => selection},
        proofs: %{"storefront" => proof}
      )
      |> Repo.update!()

    %{owner: owner, ref: ref, token: token, tenant: tenant, scope: scope, c: c}
  end

  defp enqueue(f), do: ProviderRefreshWorker.enqueue(f.ref, f.scope, f.c.id, f.c.auth_version)

  test "one explicit durable refresh invalidates old proof without enqueueing inference", f do
    assert {:ok, job} = enqueue(f)
    assert job.max_attempts == 1
    refute inspect(job.args) =~ "PRIVATE"
    assert :ok = ProviderRefreshWorker.perform(Repo.reload!(job), Client)
    c = Repo.reload!(f.c)
    assert c.auth_version == f.c.auth_version + 1
    assert c.status == "pending_proof"
    assert c.proofs == %{}
    assert c.selections == f.c.selections
    refute ProfileProof.valid?(c, "storefront")
    assert Repo.aggregate(Scope.owned_query(Run, f.scope), :count) == 0
    assert Repo.aggregate(Oban.Job, :count) == 1

    assert {:cancel, :provider_refresh_unavailable} =
             ProviderRefreshWorker.perform(Repo.reload!(job), Client)

    assert Process.get(:refresh_calls) == 1
  end

  test "claim retains locked current catalog and choices changed during network work", f do
    {:ok, job} = enqueue(f)
    selection = put_in(f.c.selections, ["storefront", "reasoning"], "medium")
    catalog = %{"models" => [%{"slug" => "new-current"}]}

    Process.put(:refresh_callback, fn ->
      Repo.update!(
        Ecto.Changeset.change(Repo.reload!(f.c),
          catalog: catalog,
          selections: selection,
          proofs: %{"admin" => %{"completed" => true}}
        )
      )
    end)

    assert :ok = ProviderRefreshWorker.perform(Repo.reload!(job), Client)
    c = Repo.reload!(f.c)
    assert c.catalog == catalog
    assert c.selections == selection
    assert c.proofs == %{}
  end

  for denied <- [:logout, :disabled_owner, :expiry, :scope] do
    test "#{denied} before enqueue or execution never reaches the provider", f do
      {:ok, job} = enqueue(f)
      deny(unquote(denied), f)
      assert {:error, _} = enqueue(f)

      assert {:cancel, :provider_refresh_unavailable} =
               ProviderRefreshWorker.perform(Repo.reload!(job), Client)

      assert Process.get(:refresh_calls, 0) == 0
      assert Repo.reload!(f.c).auth_version == f.c.auth_version
    end

    test "#{denied} during network work prevents credential adoption", f do
      {:ok, job} = enqueue(f)
      Process.put(:refresh_callback, fn -> deny(unquote(denied), f) end)

      assert {:cancel, :provider_refresh_unavailable} =
               ProviderRefreshWorker.perform(Repo.reload!(job), Client)

      c = Repo.reload!(f.c)
      assert c.auth_version == f.c.auth_version
      refute c.encrypted_credentials =~ "NEW-PRIVATE"
      assert c.refresh_lease
    end
  end

  test "replacement and disconnect fence old jobs before network and at adoption", f do
    {:ok, job} = enqueue(f)
    Process.put(:refresh_callback, fn -> Connections.disconnect(f.ref, f.scope, f.c.id) end)

    assert {:cancel, :provider_refresh_unavailable} =
             ProviderRefreshWorker.perform(Repo.reload!(job), Client)

    assert Repo.reload!(f.c).status == "disabled"

    assert {:ok, replacement} =
             Connections.put_api_key(f.ref, f.scope, :openai, "REPLACEMENT-PRIVATE")

    assert {:error, _} = enqueue(f)

    assert {:cancel, :provider_refresh_unavailable} =
             ProviderRefreshWorker.perform(Repo.reload!(job), Client)

    assert Process.get(:refresh_calls) == 1
    assert Repo.reload!(f.c).auth_version == replacement.auth_version
  end

  for failure <- [:unknown, :expired_lease] do
    test "#{failure} rotation fails closed without replay", f do
      {:ok, job} = enqueue(f)

      if unquote(failure) == :unknown do
        Process.put(:refresh_result, {:error, :oauth_unavailable})
      else
        Process.put(:refresh_callback, fn ->
          Repo.update!(
            Ecto.Changeset.change(Repo.reload!(f.c),
              refresh_until: DateTime.add(DateTime.utc_now(), -1)
            )
          )
        end)
      end

      assert {:cancel, :provider_refresh_unavailable} =
               ProviderRefreshWorker.perform(Repo.reload!(job), Client)

      c = Repo.reload!(f.c)
      assert c.status == "reauthorization_required"
      assert c.encrypted_credentials == nil
      assert c.proofs == %{}

      assert {:cancel, :provider_refresh_unavailable} =
               ProviderRefreshWorker.perform(Repo.reload!(job), Client)

      assert Process.get(:refresh_calls) == 1
    end
  end

  test "abandoned expired lease cannot replay its rotating credential", f do
    {:ok, job} = enqueue(f)
    {:ok, _} = Connections.claim_refresh(f.ref, f.scope, f.c.id, f.c.auth_version)

    Repo.update!(
      Ecto.Changeset.change(Repo.reload!(f.c),
        refresh_until: DateTime.add(DateTime.utc_now(), -1)
      )
    )

    assert {:cancel, :provider_refresh_unavailable} =
             ProviderRefreshWorker.perform(Repo.reload!(job), Client)

    assert Process.get(:refresh_calls, 0) == 0
    assert Repo.reload!(f.c).status == "reauthorization_required"
  end

  test "credential adoption and the bound completion version roll back together", f do
    {:ok, job} = enqueue(f)

    Process.put(:refresh_callback, fn ->
      Repo.update!(Ecto.Changeset.change(Repo.reload!(job), state: "cancelled"))
    end)

    assert {:cancel, :provider_refresh_unavailable} =
             ProviderRefreshWorker.perform(Repo.reload!(job), Client)

    assert Repo.reload!(f.c).auth_version == f.c.auth_version
    assert Repo.reload!(f.c).refresh_lease
    refute Map.has_key?(Repo.reload!(job).meta, "completed_version")
  end

  test "a different scope cannot enqueue or execute refresh for this connection", f do
    {:ok, job} = enqueue(f)
    other = tenant_fixture()

    assert {:error, _} =
             ProviderRefreshWorker.enqueue(f.ref, {:tenant, other.id}, f.c.id, f.c.auth_version)

    job = %{Repo.reload!(job) | args: Map.put(Repo.reload!(job).args, "tenant_id", other.id)}
    assert {:cancel, :provider_refresh_unavailable} = ProviderRefreshWorker.perform(job, Client)
    assert Process.get(:refresh_calls, 0) == 0
    assert Repo.reload!(f.c).auth_version == f.c.auth_version
  end

  defp deny(:logout, f), do: Accounts.delete_user_session_token(f.token)
  defp deny(:disabled_owner, f), do: Accounts.disable_user(f.owner)

  defp deny(:expiry, f),
    do:
      Repo.update_all(from(s in Accounts.UserToken, where: s.id == ^f.ref.session_id),
        set: [expires_at: DateTime.add(DateTime.utc_now(:second), -1)]
      )

  defp deny(:scope, f), do: Tenants.update_tenant(f.tenant, %{status: "disabled"})
end
