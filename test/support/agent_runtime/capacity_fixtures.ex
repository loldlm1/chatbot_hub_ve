defmodule AgenticAssistantPlatformVe.AgentRuntime.CapacityFixtures do
  @moduledoc false
  import Ecto.Query
  alias AgenticAssistantPlatformVe.{AgentRuntime, Catalog, Chat, Repo}
  alias AgenticAssistantPlatformVe.AgentRuntime.{AdminFixtures, Run, TurnExecution}
  alias AgenticAssistantPlatformVe.AgentRuntime.Admin.{Authorization, Conversation, Message}

  alias AgenticAssistantPlatformVe.AgentRuntime.Inference.{
    Dispatch,
    ProfileProof,
    ProviderConnection
  }

  def seed(index, tracker) do
    scope =
      AgenticAssistantPlatformVe.TenantsFixtures.scope_fixture(%{
        name: "Owned capacity #{Ecto.UUID.generate()}"
      })

    Agent.update(tracker, &[scope.tenant_id | &1])
    setting = AgenticAssistantPlatformVe.EcommerceFixtures.connection_setting_fixture(scope)

    product =
      AgenticAssistantPlatformVe.EcommerceFixtures.ecommerce_product(%{
        name: "Zapatos capacidad",
        price_min: "0.00",
        price_max: "0.00"
      })

    {:ok, {_, _}} = Catalog.upsert_product(scope, setting, product, enqueue_chunk_index?: false)

    selections =
      Map.new([{"storefront", "low"}, {"admin", "medium"}], fn {profile, reasoning} ->
        {profile,
         %{"model" => "synthetic/capacity", "reasoning" => reasoning, "context_window" => 131_072}}
      end)

    proofs =
      Map.new(selections, fn {profile, selection} ->
        {profile,
         %{
           "completed" => true,
           "auth_version" => 1,
           "selection_digest" => Base.encode16(ProfileProof.digest(selection), case: :lower)
         }}
      end)

    Repo.insert!(
      %ProviderConnection{
        tenant_id: scope.tenant_id,
        provider: "openai",
        auth_mode: "api_key",
        encrypted_credentials: Jason.encode!(%{"api_key" => "SYNTHETIC-CAPACITY-ONLY"}),
        subject_digest: :crypto.hash(:sha256, Ecto.UUID.generate()),
        status: "ready",
        selections: selections,
        proofs: proofs
      },
      log: false
    )

    %{scope: scope, staff: if(index <= 5, do: AdminFixtures.staff(scope.tenant_id))}
  end

  def enqueue_wave(fixtures) do
    stores = Enum.map(fixtures, &storefront/1)
    admins = fixtures |> Enum.take(5) |> Enum.map(&admin/1)
    stores ++ admins
  end

  def storefront(%{scope: scope}) do
    session = AgenticAssistantPlatformVe.ChatFixtures.chat_session_fixture(scope)

    {:ok, %{turn: turn}} =
      Chat.start_widget_turn(scope, session.public_id, "Zapatos capacidad",
        client_turn_id: Ecto.UUID.generate(),
        enqueue?: false
      )

    {:ok, run} = TurnExecution.enqueue(scope, turn)
    run
  end

  def admin(%{scope: scope, staff: staff}) do
    conversation =
      Repo.insert!(%Conversation{tenant_id: scope.tenant_id, session_id: staff.session.id},
        log: false
      )

    {:ok, run} =
      AgentRuntime.enqueue({:tenant, scope.tenant_id}, %{
        profile: "admin",
        admin_conversation_id: conversation.id,
        authorization: %Authorization.Authority{
          tenant_id: scope.tenant_id,
          session_id: staff.session.id
        }
      })

    Repo.insert!(
      %Message{
        conversation_id: conversation.id,
        run_id: run.id,
        role: "user",
        encrypted_content: "Consulta el producto autorizado y organiza el trabajo",
        content_expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
      },
      log: false
    )

    run
  end

  # Called only after both peer VMs (and all owned fixture work) have stopped.
  def cleanup(ids) do
    runs = Repo.all(from(r in Run, where: r.tenant_id in ^ids, select: r.id), log: false)
    dispatches = Repo.all(from(d in Dispatch, where: d.run_id in ^runs, select: d.id), log: false)
    tenant_ids = Enum.map(ids, &Integer.to_string/1)

    {:ok, _} =
      Repo.transaction(fn ->
        Repo.delete_all(
          from(j in Oban.Job,
            where:
              fragment("?->>'run_id' = ANY(?)", j.args, type(^runs, {:array, :string})) or
                fragment(
                  "?->>'dispatch_id' = ANY(?)",
                  j.args,
                  type(^dispatches, {:array, :string})
                ) or
                (j.worker == "AgenticAssistantPlatformVe.AgentMemory.Workers.IngestTurnWorker" and
                   fragment(
                     "?->>'tenant_id' = ANY(?)",
                     j.args,
                     type(^tenant_ids, {:array, :string})
                   ))
          ),
          log: false
        )

        Repo.delete_all(from(e in AgentRuntime.Admin.Effect, where: e.run_id in ^runs),
          log: false
        )

        Repo.delete_all(from(a in AgentRuntime.Admin.Approval, where: a.run_id in ^runs),
          log: false
        )

        Repo.delete_all(
          from(r in AgentRuntime.Inference.Reservation, where: r.dispatch_id in ^dispatches),
          log: false
        )

        Repo.delete_all(from(d in Dispatch, where: d.id in ^dispatches), log: false)
        Repo.delete_all(from(r in Run, where: r.id in ^runs), log: false)
        Repo.delete_all(from(c in Conversation, where: c.tenant_id in ^ids), log: false)

        Repo.delete_all(from(s in AgentRuntime.Admin.StaffSession, where: s.tenant_id in ^ids),
          log: false
        )

        Repo.delete_all(from(i in AgentRuntime.Admin.Integration, where: i.tenant_id in ^ids),
          log: false
        )

        Repo.delete_all(from(t in AgenticAssistantPlatformVe.Tenants.Tenant, where: t.id in ^ids),
          log: false
        )
      end)
  end
end
