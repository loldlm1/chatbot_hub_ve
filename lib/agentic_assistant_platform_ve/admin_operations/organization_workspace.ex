defmodule AgenticAssistantPlatformVe.AdminOperations.OrganizationWorkspace do
  @moduledoc """
  Organization-scoped owner read model for assistant, RAG, and widget readiness.

  This contract exposes aggregate counts and public identifiers only. It excludes
  raw product payloads, credentials, prompts, transcripts, provider bodies, and
  unfiltered metadata.
  """

  import Ecto.Query

  alias AgenticAssistantPlatformVe.Assistants
  alias AgenticAssistantPlatformVe.Assistants.Assistant
  alias AgenticAssistantPlatformVe.Assistants.Expertise
  alias AgenticAssistantPlatformVe.Assistants.ExpertiseProfile
  alias AgenticAssistantPlatformVe.Assistants.KnowledgeScope
  alias AgenticAssistantPlatformVe.Catalog.ProductDocument
  alias AgenticAssistantPlatformVe.Catalog.SyncRun
  alias AgenticAssistantPlatformVe.Chat.Session
  alias AgenticAssistantPlatformVe.OrganizationWidget
  alias AgenticAssistantPlatformVe.Organizations
  alias AgenticAssistantPlatformVe.Organizations.Organization
  alias AgenticAssistantPlatformVe.RAG.Chunk
  alias AgenticAssistantPlatformVe.Repo

  @recent_limit 8

  defstruct organization_id: nil,
            organization_public_id: nil,
            organization_status: nil,
            assistant: %{},
            knowledge_scope: %{},
            membership_tenants: %{},
            scope_tenants: %{},
            catalog_products: %{},
            rag_chunks: %{},
            sync_runs: %{},
            widget_keys: %{},
            widget: %{},
            chat_sessions: %{},
            recent_widget_sessions: [],
            tenant_summaries: [],
            areas: [],
            overall_health: :unknown,
            data_state: :empty,
            missing: [],
            coverage: %{
              scope: :organization,
              raw_content: :excluded,
              credentials: :excluded,
              transcripts: :excluded
            }

  @type t :: %__MODULE__{}

  @spec load(Organization.t()) :: t()
  def load(%Organization{} = organization) do
    {:ok, %Assistant{} = assistant} =
      Assistants.ensure_default_organization_assistant(organization)

    assistant = Repo.preload(assistant, [:default_knowledge_scope])
    scope = assistant.default_knowledge_scope
    profile = profile_for(assistant)
    memberships = Organizations.list_memberships(organization)
    active_memberships = Enum.filter(memberships, &(&1.status == "active"))
    member_tenant_ids = Enum.map(active_memberships, & &1.tenant_id)
    scope_tenants = scope_tenants(scope)
    active_scope_tenant_ids = active_scope_tenant_ids(scope_tenants)

    catalog_products = count_by(ProductDocument, active_scope_tenant_ids, :catalog_status)

    rag_chunks =
      count_by(Chunk, active_scope_tenant_ids, :embedding_status, chunk_status: "active")

    sync_runs = count_by(SyncRun, active_scope_tenant_ids, :status)
    widget_keys = organization_widget_key_counts(organization)
    widget = widget_summary(organization)
    chat_sessions = organization_session_counts(organization)
    tenant_summaries = tenant_summaries(active_memberships, active_scope_tenant_ids)
    recent_widget_sessions = recent_widget_sessions(organization)

    assistant_summary = assistant_summary(assistant, profile)
    knowledge_scope_summary = knowledge_scope_summary(scope, scope_tenants)

    areas =
      areas(organization, %{
        assistant: assistant_summary,
        knowledge_scope: knowledge_scope_summary,
        catalog_products: catalog_products,
        rag_chunks: rag_chunks,
        sync_runs: sync_runs,
        widget_keys: widget_keys,
        widget: widget,
        chat_sessions: chat_sessions,
        member_tenant_count: length(member_tenant_ids)
      })

    overall_health = overall_health(areas)

    %__MODULE__{
      organization_id: organization.id,
      organization_public_id: organization.public_id,
      organization_status: organization.status,
      assistant: assistant_summary,
      knowledge_scope: knowledge_scope_summary,
      membership_tenants: %{"active" => length(member_tenant_ids)},
      scope_tenants: %{"active" => length(active_scope_tenant_ids)},
      catalog_products: catalog_products,
      rag_chunks: rag_chunks,
      sync_runs: sync_runs,
      widget_keys: widget_keys,
      widget: widget,
      chat_sessions: chat_sessions,
      recent_widget_sessions: recent_widget_sessions,
      tenant_summaries: tenant_summaries,
      areas: areas,
      overall_health: overall_health,
      data_state: data_state(areas),
      missing: for(area <- areas, area.state == :unknown, do: area.key)
    }
  end

  defp profile_for(%Assistant{} = assistant) do
    case Assistants.get_or_create_expertise_profile(assistant) do
      {:ok, %ExpertiseProfile{} = profile} -> profile
      {:error, _reason} -> %ExpertiseProfile{assistant_id: assistant.id}
    end
  end

  defp scope_tenants(%KnowledgeScope{} = scope), do: Assistants.list_scope_tenants(scope)
  defp scope_tenants(_scope), do: []

  defp active_scope_tenant_ids(scope_tenants) do
    scope_tenants
    |> Enum.filter(&(&1.status == "active"))
    |> Enum.map(& &1.tenant_id)
  end

  defp count_by(schema, tenant_ids, field, opts \\ [])

  defp count_by(_schema, [], _field, _opts), do: %{}

  defp count_by(schema, tenant_ids, field, opts) do
    schema
    |> where([record], record.tenant_id in ^tenant_ids)
    |> maybe_filter_chunk_status(opts)
    |> group_by([record], field(record, ^field))
    |> select([record], {field(record, ^field), count(record.id)})
    |> Repo.all()
    |> Map.new(fn {key, count} -> {to_string(key || "unknown"), count} end)
  end

  defp maybe_filter_chunk_status(query, chunk_status: status) do
    where(query, [chunk], chunk.chunk_status == ^status)
  end

  defp maybe_filter_chunk_status(query, _opts), do: query

  defp organization_widget_key_counts(%Organization{} = organization) do
    OrganizationWidget.list_keys(organization)
    |> Enum.group_by(& &1.status)
    |> Map.new(fn {status, keys} -> {status, length(keys)} end)
  end

  defp widget_summary(%Organization{} = organization) do
    case OrganizationWidget.get_settings(organization) do
      nil ->
        %{
          configured: false,
          enabled: false,
          assistant_public_id: nil,
          assistant_role: nil
        }

      settings ->
        settings = Repo.preload(settings, :assistant)

        %{
          configured: true,
          enabled: settings.enabled,
          assistant_public_id: settings.assistant && settings.assistant.public_id,
          assistant_role: settings.assistant && settings.assistant.role
        }
    end
  end

  defp organization_session_counts(%Organization{} = organization) do
    Session
    |> where([session], session.scope_type == "organization")
    |> where([session], session.organization_id == ^organization.id)
    |> group_by([session], session.status)
    |> select([session], {session.status, count(session.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp recent_widget_sessions(%Organization{} = organization) do
    Session
    |> where([session], session.scope_type == "organization")
    |> where([session], session.organization_id == ^organization.id)
    |> order_by([session], desc: session.last_seen_at, desc: session.id)
    |> limit(^@recent_limit)
    |> select([session], %{
      public_id: session.public_id,
      status: session.status,
      origin: session.origin,
      last_seen_at: session.last_seen_at
    })
    |> Repo.all()
  end

  defp tenant_summaries(active_memberships, active_scope_tenant_ids) do
    tenant_ids = Enum.map(active_memberships, & &1.tenant_id)
    scoped = MapSet.new(active_scope_tenant_ids)
    product_counts = active_product_counts_by_tenant(tenant_ids)
    chunk_counts = chunk_counts_by_tenant(tenant_ids)
    latest_syncs = latest_sync_by_tenant(tenant_ids)

    Enum.map(active_memberships, fn membership ->
      tenant = membership.tenant
      chunk_summary = Map.get(chunk_counts, tenant.id, %{})
      latest_sync = Map.get(latest_syncs, tenant.id)

      %{
        tenant_name: tenant.name,
        tenant_public_id: tenant.public_id,
        tenant_status: tenant.status,
        relationship_type: membership.relationship_type,
        in_knowledge_scope: MapSet.member?(scoped, tenant.id),
        active_product_count: Map.get(product_counts, tenant.id, 0),
        ready_chunk_count: Map.get(chunk_summary, "ready", 0),
        pending_chunk_count: Map.get(chunk_summary, "pending", 0),
        failed_chunk_count: Map.get(chunk_summary, "failed", 0),
        latest_sync_status: latest_sync && latest_sync.status,
        latest_sync_at: latest_sync && latest_sync.at
      }
    end)
  end

  defp active_product_counts_by_tenant([]), do: %{}

  defp active_product_counts_by_tenant(tenant_ids) do
    ProductDocument
    |> where([product], product.tenant_id in ^tenant_ids)
    |> where([product], product.catalog_status == "active")
    |> group_by([product], product.tenant_id)
    |> select([product], {product.tenant_id, count(product.id)})
    |> Repo.all()
    |> Map.new()
  end

  defp chunk_counts_by_tenant([]), do: %{}

  defp chunk_counts_by_tenant(tenant_ids) do
    Chunk
    |> where([chunk], chunk.tenant_id in ^tenant_ids)
    |> where([chunk], chunk.chunk_status == "active")
    |> group_by([chunk], [chunk.tenant_id, chunk.embedding_status])
    |> select([chunk], {chunk.tenant_id, chunk.embedding_status, count(chunk.id)})
    |> Repo.all()
    |> Enum.reduce(%{}, fn {tenant_id, status, count}, acc ->
      Map.update(acc, tenant_id, %{status => count}, &Map.put(&1, status, count))
    end)
  end

  defp latest_sync_by_tenant([]), do: %{}

  defp latest_sync_by_tenant(tenant_ids) do
    SyncRun
    |> where([run], run.tenant_id in ^tenant_ids)
    |> order_by([run], desc: run.inserted_at, desc: run.id)
    |> Repo.all()
    |> Enum.reduce(%{}, fn run, acc ->
      Map.put_new(acc, run.tenant_id, %{
        status: run.status,
        at: run.finished_at || run.started_at || run.inserted_at
      })
    end)
  end

  defp assistant_summary(%Assistant{} = assistant, %ExpertiseProfile{} = profile) do
    warnings = Expertise.warnings(profile)

    %{
      public_id: assistant.public_id,
      name: assistant.name,
      role: assistant.role,
      status: assistant.status,
      expertise_enabled: profile.enabled,
      expertise_warning_count: length(warnings),
      expertise_warnings: Enum.map(warnings, &Map.take(&1, [:code, :message]))
    }
  end

  defp knowledge_scope_summary(%KnowledgeScope{} = scope, scope_tenants) do
    %{
      public_id: scope.public_id,
      name: scope.name,
      status: scope.status,
      active_tenant_count: Enum.count(scope_tenants, &(&1.status == "active"))
    }
  end

  defp knowledge_scope_summary(_scope, _scope_tenants) do
    %{
      public_id: nil,
      name: nil,
      status: "missing",
      active_tenant_count: 0
    }
  end

  defp areas(%Organization{} = organization, data) do
    [
      %{
        key: :assistant,
        label: "Assistant",
        state: assistant_health(organization, data),
        summary:
          "#{data.assistant.status} · #{data.knowledge_scope.active_tenant_count} scoped tenants"
      },
      %{
        key: :knowledge,
        label: "Knowledge",
        state: knowledge_health(data),
        summary:
          "#{count(data.catalog_products, "active")} active products · #{count(data.rag_chunks, "ready")} ready chunks"
      },
      %{
        key: :sync,
        label: "Catalog sync",
        state: sync_health(data),
        summary:
          "#{count(data.sync_runs, "succeeded")} succeeded · #{count(data.sync_runs, "failed")} failed"
      },
      %{
        key: :widget,
        label: "Widget",
        state: widget_health(data),
        summary:
          "#{count(data.widget_keys, "active")} active tokens · #{data.member_tenant_count} member tenants"
      },
      %{
        key: :usage,
        label: "Usage",
        state: usage_health(data),
        summary: "#{total(data.chat_sessions)} organization widget sessions"
      }
    ]
  end

  defp assistant_health(%Organization{status: status}, _data) when status != "active",
    do: :critical

  defp assistant_health(_organization, %{assistant: %{status: status}}) when status != "active",
    do: :critical

  defp assistant_health(_organization, %{knowledge_scope: %{status: status}})
       when status != "active",
       do: :attention

  defp assistant_health(_organization, %{knowledge_scope: %{active_tenant_count: 0}}),
    do: :unknown

  defp assistant_health(_organization, _data), do: :healthy

  defp knowledge_health(data) do
    cond do
      data.knowledge_scope.active_tenant_count == 0 -> :unknown
      total(data.catalog_products) == 0 -> :unknown
      count(data.rag_chunks, "failed") > 0 -> :attention
      count(data.rag_chunks, "pending") > 0 -> :attention
      count(data.rag_chunks, "ready") > 0 -> :healthy
      true -> :unknown
    end
  end

  defp sync_health(data) do
    cond do
      total(data.sync_runs) == 0 -> :unknown
      count(data.sync_runs, "failed") > 0 -> :attention
      count(data.sync_runs, "running") > 0 -> :attention
      count(data.sync_runs, "succeeded") > 0 -> :healthy
      true -> :unknown
    end
  end

  defp widget_health(data) do
    cond do
      not data.widget.configured -> :unknown
      not data.widget.enabled -> :attention
      count(data.widget_keys, "active") == 0 -> :attention
      data.member_tenant_count == 0 -> :attention
      true -> :healthy
    end
  end

  defp usage_health(data), do: if(total(data.chat_sessions) > 0, do: :healthy, else: :unknown)

  defp overall_health(areas) do
    cond do
      Enum.any?(areas, &(&1.state == :critical)) -> :critical
      Enum.any?(areas, &(&1.state == :attention)) -> :attention
      Enum.all?(areas, &(&1.state == :healthy)) -> :healthy
      true -> :unknown
    end
  end

  defp data_state(areas) do
    cond do
      Enum.any?(areas, &(&1.state == :critical)) -> :blocked
      Enum.any?(areas, &(&1.state == :attention)) -> :degraded
      Enum.all?(areas, &(&1.state == :healthy)) -> :ready
      true -> :empty
    end
  end

  defp count(counts, key), do: Map.get(counts || %{}, key, 0)

  defp total(counts) when is_map(counts), do: counts |> Map.values() |> Enum.sum()
  defp total(_counts), do: 0
end
