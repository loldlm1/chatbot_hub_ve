# Plan: Phase 54 Agentic Assistant Platform Organization Architecture

**Generated**: 2026-06-14  
**Estimated Complexity**: Critical / Security-Sensitive  
**Status**: In progress

## Overview

Phase 54 moves the product from a tenant-only chatbot hub toward
**Agentic Assistant Platform VE** while keeping the current e-commerce assistant
stable. The phase introduces Organizations, many-to-many organization/tenant
membership, role-specific agentic assistants, explicit knowledge scopes, and the
first organization-scoped private widget path that can search across allowed
tenant catalogs.

The implementation must stay simple: Phoenix remains a modular monolith, Spree
and other e-commerce systems remain the source of truth, the current read-only
e-commerce contract stays read-only, and cross-tenant RAG can only access
tenants explicitly assigned to an assistant knowledge scope.

## Accepted Product Decisions

- Product identity becomes **Agentic Assistant Platform VE**.
- `Organization` is the platform term for malls, franchises, networks, or
  similar multi-tenant groups.
- A `Tenant` can belong to many organizations. Do not add
  `tenants.organization_id`.
- The current tenant assistant remains the e-commerce/storefront assistant.
- The model must allow many role-specific agentic assistants, including tenant
  e-commerce assistants and organization catalog assistants.
- `Connection` is a domain concept already represented by
  `Ecommerce.ConnectionSetting`; do not create a duplicate connection table.
- Cross-tenant RAG starts from existing Phoenix-owned synced catalog/RAG data.
- Live facts must be fetched from each product's owning tenant connection.
- Organization widgets are private to allowed origins and organization widget
  credentials. Unknown external sites must be blocked.
- Flutter organization/admin API design is out of Phase 54 scope because REST
  versus GraphQL is intentionally undecided.
- Organization admins are expected to be Phoenix-managed later, but Phase 54
  only creates the platform model and owner-admin controls needed for staging.
- Tenant/store commerce admin remains owned by the Rails/Spree e-commerce
  systems unless a later phase explicitly changes that boundary.

## Technical Rebrand Decision

A full internal rename from `chatbot_hub_ve` / `ChatbotHubVe` to
`agentic_assistant_platform_ve` / `AgenticAssistantPlatformVe` is viable because
the project is still development/staging-only. It is still high-churn: OTP app
name, module namespace, file paths, Mix aliases, release command names, deploy
image/service names, database names, widget globals, storage keys, CSS hooks,
tests, docs, and staging scripts all contain the current name.

Phase 54 should rebrand product/docs/admin copy and create a technical rename
inventory, but the full namespace/release rename should be a separate Phase 55
unless the user explicitly chooses to trade Phase 54 velocity for rename churn.
If Phase 55 does the rename, it must preserve public widget compatibility with
aliases or an intentional migration plan.

## Non-Goals

- No cart, checkout, order mutation, reservation, product mutation, or support
  handoff.
- No Flutter organization API implementation.
- No REST versus GraphQL decision for the future Flutter app.
- No Rails/Spree tenant admin rewrite.
- No microservices or new runtime.
- No direct mobile/client calls to tenant e-commerce systems for assistant/RAG
  behavior.
- No raw tokens, prompts, transcripts, provider bodies, tool arguments, tool
  results, credentials, or hidden reasoning exposed in widgets, admin, logs,
  telemetry, audit, or errors.
- No unrestricted cross-tenant search. Organization RAG must always come from an
  explicit assistant knowledge scope.

## Prerequisites

- Read `AGENTS.md`, `docs/architecture.md`, `docs/security.md`, and
  `docs/planner-execution-discipline.md` before implementation.
- Execute exactly one Sprint per batch because this plan touches cross-tenant
  scoping, widget credentials, origin authorization, chat session ownership,
  RAG query boundaries, and live external calls.
- Use `mix ecto.gen.migration migration_name_using_underscores` for migrations.
- Use focused tests for each Sprint, then `mix precommit` at each handoff unless
  the environment cannot support it.
- For widget/browser-facing Sprints, run token-efficient browser QA after native
  Mix checks.
- Commit once per completed Sprint before moving to the next Sprint.

## Architecture References

Local references:

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/ecommerce-integration-contract.md`
- `docs/planner-execution-discipline.md`
- `/home/loldlm/elixir_projects/chatbot_hub_platform_plan/PLAN.md`
- `lib/chatbot_hub_ve/tenants.ex`
- `lib/chatbot_hub_ve/tenants/scope.ex`
- `lib/chatbot_hub_ve/tenants/assistant_profile.ex`
- `lib/chatbot_hub_ve/ecommerce/connection_setting.ex`
- `lib/chatbot_hub_ve/catalog/product_document.ex`
- `lib/chatbot_hub_ve/rag/retriever.ex`
- `lib/chatbot_hub_ve/rag/query.ex`
- `lib/chatbot_hub_ve/rag/live_facts.ex`
- `lib/chatbot_hub_ve/chat/session.ex`
- `lib/chatbot_hub_ve/chat/message.ex`
- `lib/chatbot_hub_ve/chat/turn.ex`
- `lib/chatbot_hub_ve/widget.ex`
- `lib/chatbot_hub_ve_web/plugs/widget_auth.ex`

External reference used for planning:

- Ecto 3.x HexDocs via Context7: join schemas should use foreign keys, indexes,
  unique pair constraints, and changeset/database constraints for many-to-many
  relationships.

## Proposed Data Model

Initial tables and ownership:

```text
organizations
  public_id, name, status, kind, settings, metadata

organization_tenants
  organization_id, tenant_id, relationship_type, status, display_order, metadata

organization_origins
  organization_id, origin, status

agentic_assistants
  public_id, scope_type, organization_id, tenant_id, role, name, status,
  default_knowledge_scope_id, settings, metadata

assistant_expertise_profiles
  assistant_id, enabled, domain_label, structured guidance fields, operator_notes

knowledge_scopes
  public_id, organization_id, name, status, visibility, settings, metadata

knowledge_scope_tenants
  knowledge_scope_id, tenant_id, status, priority, metadata

organization_widget_settings
  organization_id, assistant_id, enabled, appearance/runtime fields, metadata

organization_widget_keys
  organization_id, name, token_prefix, token_digest, scopes, status, expiration,
  rotation metadata
```

Existing tables remain:

```text
tenants
ecommerce_connection_settings
catalog_products
rag_chunks
tenant_origins
api_keys
widget_settings
tenant_assistant_profiles
chat_sessions
chat_messages
chat_turns
```

`tenant_assistant_profiles` remains a compatibility table until the new
assistant profile model is proven. Later Sprints can migrate tenant profiles
into `assistant_expertise_profiles` without changing shopper-visible behavior.

## Sprint 1: Architecture Contract And Rebrand Baseline

**Goal**: Lock the product language, domain model, DB diagrams, and technical
rename decision before migrations or code changes.

**Demo/Validation**:

- A reader can distinguish Organization, Tenant, Connection, Agentic Assistant,
  Knowledge Scope, Tenant Widget, and Organization Widget.
- The docs explain why full technical rename is deferred to Phase 55 by default.
- Diagrams are compact enough for humans and agents to use without reading the
  full historical platform plan.

### Task 1.1: Add platform rebrand contract

- **Location**:
  - `docs/platform-rebrand.md`
- **Description**: Document the external product identity as Agentic Assistant
  Platform VE while preserving current technical app names until a dedicated
  rename phase.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Defines product name, internal app-name policy, public widget compatibility
    policy, and Phase 55 rename gate.
  - Explicitly states e-commerce is the first vertical, not the platform
    boundary.
- **Validation**:
  - Proofread changed docs.

### Task 1.2: Add organization and assistant model doc

- **Location**:
  - `docs/organization-tenant-model.md`
- **Description**: Define Organization, Tenant, Connection, Agentic Assistant,
  Knowledge Scope, Organization Widget, and the future Flutter boundary.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - States tenants may belong to many organizations.
  - States connections are existing e-commerce connection settings.
  - States assistants are role-specific and may be tenant-scoped or
    organization-scoped.
  - States Flutter API implementation is deferred.
- **Validation**:
  - Proofread changed docs.

### Task 1.3: Add versioned DB architecture doc

- **Location**:
  - `docs/db-architecture-v1.md`
- **Description**: Add the first compact DB architecture document for
  organizations, assistants, knowledge scopes, widget credentials, and chat
  ownership changes.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Lists planned tables, ownership, key constraints, and scoped query rules.
  - Distinguishes product architecture from DB architecture.
  - Marks mutable commerce tables as out of scope.
- **Validation**:
  - Proofread changed docs.

### Task 1.4: Add compact Mermaid diagrams

- **Location**:
  - `docs/diagrams/phase-54/01_platform_context_v1.mmd`
  - `docs/diagrams/phase-54/02_org_tenant_db_v1.mmd`
  - `docs/diagrams/phase-54/03_cross_tenant_rag_flow_v1.mmd`
  - `docs/diagrams/phase-54/04_widget_scope_auth_v1.mmd`
- **Description**: Add small context, ER, sequence, and auth-boundary diagrams
  for Phase 54.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Each diagram fits on one screen and avoids full historical mall/checkout
    scope.
  - The RAG flow shows tenant-scoped products and per-connection live facts.
  - The widget diagram shows organization origin and organization token checks.
- **Validation**:
  - Mermaid syntax review by inspection.

### Task 1.5: Update local architecture references

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Add Phase 54 language and security invariants without
  rewriting completed historical phases.
- **Dependencies**: Tasks 1.1-1.4.
- **Acceptance Criteria**:
  - Architecture docs mention Organizations and agentic assistants.
  - Security docs state cross-tenant access requires explicit knowledge scopes.
  - Roadmap records Phase 52, Phase 53, and planned Phase 54 status if missing.
- **Validation**:
  - Proofread changed docs.
  - `mix format --check-formatted` is not required for docs-only changes.

## Sprint 2: Organization Data Foundation

**Goal**: Add Organizations and many-to-many organization/tenant membership
without affecting current tenant widget behavior.

**Demo/Validation**:

- Owner-side context tests can create organizations, attach/detach tenants, and
  show one tenant belonging to multiple organizations.
- Existing tenant tests and widget auth tests still pass unchanged.

### Task 2.1: Add organization migrations

- **Location**:
  - New migration under `priv/repo/migrations/`
- **Description**: Create `organizations`, `organization_tenants`, and
  `organization_origins`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `organizations.public_id` is unique and uses `org_` prefix.
  - `organization_tenants` has foreign keys to organizations and tenants.
  - `organization_tenants` has a unique index on
    `[:organization_id, :tenant_id]`.
  - `organization_origins` has unique `[:organization_id, :origin]`.
  - Status and relationship type checks are enforced at the database level.
- **Validation**:
  - Migration review for rollback, constraints, indexes, and lock risk.

### Task 2.2: Add organization schemas

- **Location**:
  - `lib/chatbot_hub_ve/organizations/organization.ex`
  - `lib/chatbot_hub_ve/organizations/organization_tenant.ex`
  - `lib/chatbot_hub_ve/organizations/organization_origin.ex`
- **Description**: Add Ecto schemas and changesets for organization records,
  memberships, and allowed origins.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Changesets normalize names/origins and validate public ID format.
  - Changesets enforce status, relationship type, metadata map shape, and
    database constraints.
  - Inspect output does not expose secrets because no credential fields exist.
- **Validation**:
  - `mix test test/chatbot_hub_ve/organizations_test.exs` after Task 2.3.

### Task 2.3: Add Organizations context

- **Location**:
  - `lib/chatbot_hub_ve/organizations.ex`
  - `test/chatbot_hub_ve/organizations_test.exs`
- **Description**: Add context functions for creating/updating organizations,
  fetching by public ID, listing tenants, adding/removing memberships, and
  origin checks.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Context functions enforce organization ownership and membership lookups.
  - Tests prove one tenant can belong to two organizations.
  - Tests prove duplicate membership is rejected.
  - Tests prove origin checks are organization-scoped.
- **Validation**:
  - `mix test test/chatbot_hub_ve/organizations_test.exs`
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 2.4: Add owner-admin organization read controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/organizations_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/organizations_live/show.ex`
  - `lib/chatbot_hub_ve_web/router.ex`
  - `test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
- **Description**: Add minimal owner-only LiveView screens to create
  organizations, view memberships, and add/remove tenants.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Owner can create an organization and add existing tenants.
  - LiveViews never show raw tokens, credentials, prompts, provider payloads, or
    transcripts.
  - All reads/mutations go through `Organizations` context functions.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
  - Browser QA after native checks because this is owner-visible UI.

## Sprint 3: Agentic Assistant And Knowledge Scope Foundation

**Goal**: Add role-specific assistants and explicit knowledge scopes while
preserving existing tenant assistant behavior.

**Demo/Validation**:

- A tenant can have a tenant e-commerce assistant.
- An organization can have an organization catalog assistant.
- An organization assistant knowledge scope can include tenants from the
  organization.
- A tenant outside the organization cannot be added to that organization
  assistant's scope.

### Task 3.1: Add assistant and knowledge-scope migrations

- **Location**:
  - New migration under `priv/repo/migrations/`
- **Description**: Create `agentic_assistants`,
  `assistant_expertise_profiles`, `knowledge_scopes`, and
  `knowledge_scope_tenants`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `agentic_assistants.scope_type` supports `tenant` and `organization`.
  - Exactly one of `tenant_id` or `organization_id` is required by check
    constraint.
  - Assistant `role` supports at least `tenant_ecommerce` and
    `organization_catalog`.
  - `knowledge_scope_tenants` has unique
    `[:knowledge_scope_id, :tenant_id]`.
  - Foreign keys and indexes cover all planned query paths.
- **Validation**:
  - Migration review for constraints, indexes, and rollback.

### Task 3.2: Add assistant schemas and profile compiler

- **Location**:
  - `lib/chatbot_hub_ve/assistants/assistant.ex`
  - `lib/chatbot_hub_ve/assistants/expertise_profile.ex`
  - `lib/chatbot_hub_ve/assistants/knowledge_scope.ex`
  - `lib/chatbot_hub_ve/assistants/knowledge_scope_tenant.ex`
  - `lib/chatbot_hub_ve/assistants/expertise.ex`
  - `test/chatbot_hub_ve/assistants/expertise_test.exs`
- **Description**: Add assistant data schemas and a generalized expertise
  compiler based on the current bounded tenant expertise profile semantics.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - New compiler preserves existing rules: no unrestricted prompt editor, no
    product facts, no credentials, no global safety duplication.
  - Tests cover tenant assistant and organization assistant profile previews.
  - Existing `ChatbotHubVe.Chat.TenantExpertise` behavior is unchanged.
- **Validation**:
  - `mix test test/chatbot_hub_ve/assistants/expertise_test.exs`
  - `mix test test/chatbot_hub_ve/chat/tenant_expertise_test.exs`

### Task 3.3: Add Assistants context

- **Location**:
  - `lib/chatbot_hub_ve/assistants.ex`
  - `test/chatbot_hub_ve/assistants_test.exs`
- **Description**: Add context functions for creating assistants, creating
  default knowledge scopes, adding/removing knowledge-scope tenants, and
  resolving active assistants.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Organization-scoped assistants can only include tenants that belong to the
    organization.
  - Tenant-scoped assistants can only include their own tenant by default.
  - Disabled assistants or scopes cannot be used for runtime retrieval.
  - Tests cover cross-organization tenant rejection.
- **Validation**:
  - `mix test test/chatbot_hub_ve/assistants_test.exs`

### Task 3.4: Add default assistant provisioning

- **Location**:
  - `lib/chatbot_hub_ve/assistants.ex`
  - `lib/chatbot_hub_ve/tenants.ex`
  - `lib/chatbot_hub_ve/organizations.ex`
  - `test/chatbot_hub_ve/assistants_test.exs`
- **Description**: Provision default tenant e-commerce assistants and default
  organization catalog assistants without migrating the old tenant profile
  table yet.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Creating or resolving a tenant can create a default tenant assistant.
  - Creating or resolving an organization can create a default organization
    assistant and knowledge scope.
  - Provisioning is idempotent under uniqueness conflicts.
- **Validation**:
  - `mix test test/chatbot_hub_ve/assistants_test.exs`
  - `mix test test/chatbot_hub_ve/tenants_test.exs`
  - `mix test test/chatbot_hub_ve/organizations_test.exs`

## Sprint 4: Runtime Scope And Chat Ownership Refactor

**Goal**: Allow chat runtime to operate on a tenant assistant or organization
assistant without breaking existing tenant widget sessions.

**Demo/Validation**:

- Existing tenant widget sessions still work with `tenant_id`.
- Organization assistant sessions can be persisted with organization/assistant
  ownership.
- Context APIs reject cross-scope session, message, and turn access.

### Task 4.1: Add runtime assistant scope structs

- **Location**:
  - `lib/chatbot_hub_ve/assistants/runtime_scope.ex`
  - `test/chatbot_hub_ve/assistants/runtime_scope_test.exs`
- **Description**: Introduce a runtime scope that carries assistant identity,
  scope type, organization or tenant identity, allowed tenant IDs, and public
  owner IDs.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Tenant assistant runtime scope can be derived from existing
    `Tenants.Scope`.
  - Organization assistant runtime scope can be derived from an active
    organization assistant and knowledge scope.
  - Runtime scope exposes no tokens or credentials.
- **Validation**:
  - `mix test test/chatbot_hub_ve/assistants/runtime_scope_test.exs`

### Task 4.2: Add chat ownership migration

- **Location**:
  - New migration under `priv/repo/migrations/`
- **Description**: Extend `chat_sessions`, `chat_messages`, and `chat_turns`
  with assistant/organization ownership fields while preserving existing tenant
  rows.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Existing rows remain valid and tenant-owned.
  - Organization rows can reference `organization_id` and `assistant_id`.
  - Check constraints prevent ownerless sessions/messages/turns.
  - Indexes support tenant-scoped and organization-scoped lookup paths.
  - Migration avoids destructive data loss.
- **Validation**:
  - Migration review for constraints, indexes, nullability, and rollback.

### Task 4.3: Refactor chat session store for runtime scopes

- **Location**:
  - `lib/chatbot_hub_ve/chat/session.ex`
  - `lib/chatbot_hub_ve/chat/session_store.ex`
  - `lib/chatbot_hub_ve/chat/message.ex`
  - `lib/chatbot_hub_ve/chat/message_store.ex`
  - `lib/chatbot_hub_ve/chat/turn.ex`
  - `lib/chatbot_hub_ve/chat/turn_store.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
  - `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Teach chat persistence to accept tenant scope or assistant
  runtime scope while keeping existing public `Chat` tenant APIs stable.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Existing `Chat.start_session(%Tenants.Scope{}, ...)` behavior is unchanged.
  - New runtime-scope functions persist organization assistant sessions.
  - Tests prove tenant scopes cannot read organization sessions and vice versa.
  - Tests prove two organizations cannot read each other's sessions.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat_test.exs`
  - `mix test test/chatbot_hub_ve/chat_turn_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

### Task 4.4: Preserve existing widget and admin behavior

- **Location**:
  - Existing widget controllers and admin tests.
- **Description**: Add regression tests around current tenant widget public API
  and owner admin session/turn views after chat ownership changes.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Existing tenant widget API payloads do not expose new internal
    organization/assistant IDs.
  - Admin diagnostics remain tenant-scoped and safe.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `mix test test/chatbot_hub_ve/admin_operations/session_workspace_test.exs`
  - `mix test test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`

## Sprint 5: Cross-Tenant RAG Retrieval

**Goal**: Add explicit knowledge-scope retrieval across allowed tenant catalogs
without changing existing tenant RAG behavior.

**Demo/Validation**:

- Tenant RAG still filters by one tenant.
- Organization assistant RAG searches only tenants in its knowledge scope.
- Results include safe store/source identity for final-answer grounding.

### Task 5.1: Add retrieval scope query type

- **Location**:
  - `lib/chatbot_hub_ve/rag/retrieval_scope.ex`
  - `lib/chatbot_hub_ve/rag/query.ex`
  - `test/chatbot_hub_ve/rag/query_test.exs`
- **Description**: Introduce a retrieval scope that can represent either a
  single tenant or an allowed tenant set from an assistant knowledge scope.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Existing `Query.new(%Tenants.Scope{}, ...)` still works.
  - New query path stores allowed tenant IDs and safe owner metadata.
  - Query metadata does not include secrets or raw tokens.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/query_test.exs`

### Task 5.2: Add scoped multi-tenant retrieval queries

- **Location**:
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `test/chatbot_hub_ve/rag/retriever_test.exs`
- **Description**: Extend chunk and product retrieval to filter by an allowed
  tenant ID set when given an organization assistant retrieval scope.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Tenant retrieval SQL still uses exact `tenant_id == scope.tenant_id`.
  - Organization retrieval SQL uses only allowed tenant IDs loaded from
    `Assistants`.
  - Tests prove products from unscoped tenants never appear.
  - Query limits remain bounded.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/retriever_test.exs`

### Task 5.3: Add safe organization retrieval traces

- **Location**:
  - `lib/chatbot_hub_ve/rag/retrieval_trace.ex`
  - `lib/chatbot_hub_ve/rag/traces.ex`
  - `test/chatbot_hub_ve/rag/traces_test.exs`
- **Description**: Extend retrieval trace metadata to record safe organization
  assistant context and tenant counts without raw prompts, raw messages, or
  internal IDs in public projections.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Owner diagnostics can distinguish tenant versus organization retrieval.
  - Public/widget metadata does not expose database IDs, internal retrieval
    ranks, raw messages, or unredacted query text beyond existing safe policy.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/traces_test.exs`
  - `mix test test/chatbot_hub_ve/admin_operations/prompt_evidence_test.exs`

## Sprint 6: Cross-Tenant Live Facts And Presentation

**Goal**: Enrich organization assistant results with per-product live facts from
each product's owning connection and present store-aware citations safely.

**Demo/Validation**:

- Organization assistant result sets can contain products from multiple tenants.
- Live facts are grouped by owning connection and tenant.
- Public citations identify the product/store safely without exposing internal
  IDs or credentials.

### Task 6.1: Add grouped live facts enrichment

- **Location**:
  - `lib/chatbot_hub_ve/rag/live_facts.ex`
  - `test/chatbot_hub_ve/rag/live_facts_test.exs`
- **Description**: Add organization retrieval enrichment that groups products
  by tenant and `ecommerce_connection_setting_id`, resolves each connection
  server-side, calls bounded live facts, and merges results.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Existing single-tenant live facts behavior remains unchanged.
  - Organization enrichment never uses a browser token.
  - Missing/failed connection groups degrade safely without failing all groups.
  - Total live-facts requests and products remain bounded.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/live_facts_test.exs`

### Task 6.2: Add safe store-aware product result metadata

- **Location**:
  - `lib/chatbot_hub_ve/rag/product_result.ex`
  - `lib/chatbot_hub_ve/rag/citations.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/rag/citations_test.exs`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Include safe tenant/store display context in internal
  grounding and public citations.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Public citations may include safe store display name or source label.
  - Public citations do not include tenant database ID, organization database
    ID, connection setting ID, token prefixes, provider payloads, or raw
    metadata.
  - Final-answer validation still rejects unsupported stock/price/policy claims.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/citations_test.exs`
  - `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`

### Task 6.3: Add organization assistant prompt context

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/prompts/evidence_layers.ex`
  - `lib/chatbot_hub_ve/chat/runtime/capability_manifest.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/capability_manifest_test.exs`
- **Description**: Add safe organization assistant context and capability
  manifest entries so the LLM knows it is answering for an organization-scoped
  assistant across multiple stores.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Prompt layers include safe organization/assistant role labels only.
  - Prompt layers do not expose full knowledge-scope internals, credentials, raw
    provider settings, or raw tool payloads.
  - Capability manifest still preserves read-only commerce boundaries.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/capability_manifest_test.exs`

## Sprint 7: Organization Widget Credential And Auth Boundary

**Goal**: Add private organization widget credentials, settings, and auth
without weakening existing tenant widget auth.

**Demo/Validation**:

- Organization widget auth requires organization public ID, organization widget
  token, and allowed origin.
- Tenant widget auth behavior remains unchanged.
- Disallowed origins and wrong token types are blocked with safe public errors.

### Task 7.1: Add organization widget migrations

- **Location**:
  - New migration under `priv/repo/migrations/`
- **Description**: Create `organization_widget_settings` and
  `organization_widget_keys`.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Organization widget keys store token digests only.
  - Token prefix uses a distinct organization widget prefix such as
    `aap_org_wgt` or another agreed prefix.
  - Scopes include organization widget chat access only.
  - Settings reference an active organization assistant.
- **Validation**:
  - Migration review for constraints, indexes, token storage, and rollback.

### Task 7.2: Add organization widget key crypto and context

- **Location**:
  - `lib/chatbot_hub_ve/organizations/widget_key.ex`
  - `lib/chatbot_hub_ve/organization_widget.ex`
  - `test/chatbot_hub_ve/organization_widget_test.exs`
- **Description**: Add organization widget key creation, rotation, revocation,
  digest verification, and settings management.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Raw tokens are returned only once at creation/rotation.
  - Persisted rows contain only digest, prefix, status, scopes, and safe
    metadata.
  - Constant-time comparison is used for digest checks.
  - Tests cover wrong token, revoked token, expired token, scope mismatch, and
    organization mismatch.
- **Validation**:
  - `mix test test/chatbot_hub_ve/organization_widget_test.exs`

### Task 7.3: Add organization widget auth plug

- **Location**:
  - `lib/chatbot_hub_ve_web/plugs/organization_widget_auth.ex`
  - `test/chatbot_hub_ve_web/plugs/organization_widget_auth_test.exs`
- **Description**: Add auth plug that validates organization public ID, org
  widget bearer token, organization origin, active organization, active
  assistant, and enabled settings.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Assigns an assistant runtime scope, not a raw tenant scope.
  - Returns safe JSON errors only.
  - Does not expose organization/tenant database IDs, token prefixes, digests,
    or origin internals.
  - Reuses rate limiting where practical or adds a bounded org-widget limiter.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/plugs/organization_widget_auth_test.exs`
  - `mix test test/chatbot_hub_ve_web/plugs/widget_auth_test.exs`

### Task 7.4: Add owner-admin organization widget controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/organizations_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
- **Description**: Add minimal owner-only controls to create/rotate/revoke org
  widget tokens, manage org origins, and select the organization assistant.
- **Dependencies**: Task 7.3.
- **Acceptance Criteria**:
  - Raw token is shown once and never flashed, persisted, audited, logged, or
    shown after navigation.
  - Admin page shows safe token prefix and status only after creation.
  - Audit events contain no raw tokens or digests.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
  - Browser QA after native checks.

## Sprint 8: Organization Widget API And Runtime Path

**Goal**: Add a first organization widget chat path that uses the new assistant
runtime scope and cross-tenant RAG.

**Demo/Validation**:

- An organization widget can start a private session from an allowed origin.
- It can submit a product question and receive grounded results across allowed
  tenants.
- Existing tenant widget API and browser contracts still pass.

### Task 8.1: Add organization widget API routes

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/organization_widget/session_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/organization_widget/turn_stream_controller.ex`
  - `test/chatbot_hub_ve_web/controllers/api/v1/organization_widget_controller_test.exs`
- **Description**: Add organization widget session and turn endpoints using the
  organization widget auth plug and assistant runtime scope.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - API requires organization public ID and org widget bearer token.
  - Session and turn payloads do not expose internal IDs.
  - Error codes are public-safe and aligned with current widget conventions.
  - Existing tenant widget tests still pass.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/organization_widget_controller_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`

### Task 8.2: Wire organization runtime into chat workflow

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/llm/tools_test.exs`
- **Description**: Ensure planned workflow and read-only tools accept assistant
  runtime scopes and call scoped RAG/live facts.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Tenant workflow path remains unchanged.
  - Organization workflow path uses knowledge-scope retrieval only.
  - Tool telemetry records safe scope type and tenant count, not raw user text
    or internal IDs in public views.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/llm/tools_test.exs`

### Task 8.3: Add organization embed compatibility path

- **Location**:
  - `assets/js/widget_loader.ts`
  - `assets/js/widget_frame.ts`
  - `test/chatbot_hub_ve_web/controllers/widget/embed_controller_test.exs`
  - Browser/widget tests under existing project test locations
- **Description**: Extend the existing widget loader/frame to support
  organization widget data attributes while preserving tenant widget attributes,
  globals, storage keys, routes, and CSS hooks unless intentionally versioned.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Existing tenant snippet still works.
  - New organization snippet supports `data-organization-public-id`,
    `data-assistant-public-id` when needed, and org widget token.
  - Loader never places raw widget tokens in iframe URLs.
  - Storage keys are scoped so tenant and organization sessions cannot collide.
  - Parent origin is validated at the server boundary.
- **Validation**:
  - Relevant widget JS/unit checks if present.
  - `mix assets.build`
  - Browser QA with tenant widget and organization widget smoke.

## Sprint 9: Owner Admin UX And Diagnostics

**Goal**: Make organization assistants, knowledge scopes, and organization
widget diagnostics operable by platform owners without adding Flutter APIs.

**Demo/Validation**:

- Owner can inspect an organization assistant, its tenants, RAG readiness, token
  status, and recent organization widget sessions.
- Diagnostics remain allowlisted and safe.

### Task 9.1: Add organization assistant admin controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/organizations_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
- **Description**: Add owner-only controls to enable/disable organization
  assistants, edit bounded expertise, and manage the assistant knowledge scope.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - Owner can add/remove member tenants from a knowledge scope.
  - UI blocks tenants that are not organization members.
  - Profile warnings match current tenant expertise safety rules.
  - Audit events contain only safe metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
  - Browser QA after native checks.

### Task 9.2: Add organization RAG readiness summaries

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/organization_workspace.ex`
  - `test/chatbot_hub_ve/admin_operations/organization_workspace_test.exs`
- **Description**: Add safe owner diagnostics for organization knowledge scopes:
  tenant count, active catalog product count, indexed chunk count, stale/failing
  tenant summaries, and latest sync status.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Read model is owner-only and organization-scoped.
  - Summaries do not expose raw product payloads, credentials, prompt text, raw
    messages, or provider bodies.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/organization_workspace_test.exs`

### Task 9.3: Add organization widget diagnostics

- **Location**:
  - `lib/chatbot_hub_ve/organization_widget.ex`
  - `lib/chatbot_hub_ve_web/live/admin/organizations_live/show.ex`
  - `test/chatbot_hub_ve/organization_widget_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`
- **Description**: Add owner-safe diagnostics similar to tenant widget token
  diagnosis for organization widget install issues.
- **Dependencies**: Task 9.2.
- **Acceptance Criteria**:
  - Diagnostics cover org public ID, origin, token format, token lookup, token
    status, scope, assistant status, and widget settings.
  - Diagnostics never reveal raw tokens, digests, credentials, or internal
    database IDs.
- **Validation**:
  - `mix test test/chatbot_hub_ve/organization_widget_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/organizations_live_test.exs`

## Sprint 10: Staging Validation And Phase 55 Rename Gate

**Goal**: Validate the complete Phase 54 organization widget path and decide
whether full technical renaming moves into Phase 55.

**Demo/Validation**:

- Staging has one organization with at least two tenant stores.
- Organization widget answers a product question across both tenant catalogs.
- Disallowed origins are blocked.
- Tenant widget path still works.

### Task 10.1: Add seeds or staging setup helpers

- **Location**:
  - `priv/repo/seeds.exs`
  - Optional Mix task under `lib/mix/tasks/`
  - `test/chatbot_hub_ve/seeds_test.exs`
- **Description**: Add safe local/staging setup helpers for an organization,
  tenant memberships, default assistant, knowledge scope, origins, and widget
  settings.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - Helpers are idempotent.
  - Helpers do not create or print real secrets except one-time generated widget
    tokens when explicitly requested.
  - Tests cover local-safe seed behavior.
- **Validation**:
  - `mix test test/chatbot_hub_ve/seeds_test.exs`

### Task 10.2: Run focused native validation

- **Location**:
  - Tests touched by Phase 54.
- **Description**: Run the focused Phase 54 test suite and fix regressions
  before browser/staging QA.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - Organization, assistant, RAG, live facts, chat scope, org widget, and tenant
    widget focused tests pass.
  - `mix precommit` passes or exact blocker is documented.
- **Validation**:
  - `mix test test/chatbot_hub_ve/organizations_test.exs`
  - `mix test test/chatbot_hub_ve/assistants_test.exs`
  - `mix test test/chatbot_hub_ve/rag/retriever_test.exs`
  - `mix test test/chatbot_hub_ve/rag/live_facts_test.exs`
  - `mix test test/chatbot_hub_ve/chat_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/organization_widget_controller_test.exs`
  - `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
  - `mix precommit`

### Task 10.3: Run browser and staging smoke

- **Location**:
  - Browser QA harness/scripts if present.
  - Staging runbook docs.
- **Description**: Run compact browser QA for tenant and organization widgets,
  then run a staging smoke with a real organization/tenant setup.
- **Dependencies**: Task 10.2.
- **Acceptance Criteria**:
  - Tenant widget still loads and starts a session.
  - Organization widget loads from an allowed origin.
  - Organization widget rejects a disallowed origin.
  - Organization widget returns grounded product citations from allowed tenants.
  - No raw tokens, prompts, credentials, provider bodies, internal IDs, or raw
    tool payloads appear in browser payloads or logs reviewed for the smoke.
- **Validation**:
  - Compact browser QA pass/fail summary.
  - Staging `/up` check.
  - One organization widget turn with safe audit proof.

### Task 10.4: Write Phase 55 technical rename recommendation

- **Location**:
  - `docs/platform-rebrand.md`
  - Optional new `docs/archive/phase-55-technical-namespace-rebrand-plan.md`
- **Description**: Based on Phase 54 stability, write the final recommendation
  for whether to fully rename the OTP app/module namespace in Phase 55.
- **Dependencies**: Task 10.3.
- **Acceptance Criteria**:
  - Inventory includes module namespace, OTP app, file paths, release binary,
    deploy config, image names, DB names, widget globals, storage keys, CSS
    hooks, test module names, docs, scripts, and staging runbooks.
  - If Phase 55 is recommended, it includes compatibility policy for public
    widget contracts.
- **Validation**:
  - Proofread changed docs.

## Testing Strategy

- Use focused ExUnit tests for every context-level scope rule before UI or
  widget tests.
- For migrations, review constraints, nullability, indexes, rollback, and
  existing data compatibility before running broad tests.
- For cross-tenant RAG, tests must include:
  - allowed tenant result appears,
  - unscoped tenant result does not appear,
  - disabled organization/assistant/scope does not retrieve,
  - tenant widget retrieval still only returns tenant products.
- For organization widget auth, tests must include:
  - allowed origin,
  - disallowed origin,
  - revoked token,
  - wrong organization,
  - disabled assistant,
  - disabled organization,
  - no raw secret leakage in errors.
- For browser-facing changes, run native Mix checks first, then compact
  token-efficient browser QA.
- At each Sprint handoff, run the Sprint's focused tests and `mix precommit`
  unless blocked.

## Potential Risks And Gotchas

- **Chat ownership is the riskiest refactor**: current sessions/messages/turns
  require `tenant_id`. Sprint 4 must preserve existing tenant APIs and add
  organization ownership without broad unrelated runtime rewrites.
- **Cross-tenant RAG can accidentally become global search**: all organization
  retrieval must load allowed tenant IDs from the assistant knowledge scope
  inside context/query boundaries.
- **Live facts can multiply external calls**: Sprint 6 must cap grouped calls
  and degrade partial failures safely.
- **Organization widget token handling must not weaken tenant widget tokens**:
  keep org widget credentials separate unless a future plan deliberately
  unifies token tables with strong tests.
- **Full technical rename is high-churn**: development/staging-only status
  reduces operational risk, but it does not reduce code review and regression
  cost. Keep it as Phase 55 by default.
- **Many assistants can become abstract too early**: Phase 54 should implement
  only `tenant_ecommerce` and `organization_catalog` roles, while the schema
  leaves room for future roles.
- **Flutter scope is intentionally unclear**: do not implement Flutter APIs in
  this phase. Document boundaries and leave transport choice for a future plan.
- **Admin UI can grow too much**: owner admin screens should be minimal staging
  operations surfaces, not a full organization CRM.

## Rollback Plan

- Sprints 1 and 10 docs can be reverted directly if terminology changes.
- Sprints 2, 3, and 7 add mostly independent tables; rollback by reverting code
  and rolling back migrations before dependent data is relied on.
- Sprint 4 chat ownership changes require extra caution. If Sprint 4 fails,
  stop before Sprints 5-9 and revert the chat ownership migration/code together.
- Sprints 5 and 6 can be feature-disabled by keeping organization assistant
  runtime paths disabled while tenant RAG remains active.
- Sprints 7 and 8 can be disabled by not enabling organization widget routes or
  settings; tenant widget routes must remain untouched.
- If staging validation fails after Sprint 10, disable organization widget
  settings and leave tenant widgets operating on the existing path.
