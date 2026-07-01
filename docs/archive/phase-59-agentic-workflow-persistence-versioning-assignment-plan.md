# Plan: Phase 59 Agentic Workflow Persistence, Versioning, And Assignment Model

**Generated**: 2026-07-01
**Estimated Complexity**: High / Persistence, Tenant-Organization Scoping, And
Workflow Activation Safety
**Status**: Complete
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

**Completed**: 2026-07-01. Implemented persistence contract, migration,
schemas, artifact safety, `AgenticWorkflows` context API, fixtures, focused
tests, and documentation handoff. Runtime compiler/execution, admin UI,
production seed/bootstrap, eval gates, and `Audit.Event` integration remain
deferred to later phases.

## Overview

Phase 59 is the next Agentic Workflow Builder phase after the completed Phase
57 research contract and completed Phase 58 source-bundle/compiler contract.
It should add the durable persistence model that later schema-routing,
compiler, runtime, admin builder, simulation, and eval phases can depend on.

This phase is implementation-ready. It should create the database, Ecto
schemas, context APIs, tests, fixtures, and a focused persistence contract for:

- owner-scoped workflow definitions
- immutable workflow versions
- safe storage of source-bundle and compiled-contract artifacts
- active assignment resolution by owner, assistant surface, environment, and
  rollout scope
- rollback through reassignment to a previous immutable workflow version

This phase is still not the runtime compiler, executable engine, admin builder,
eval gate, audit-event integration, or production seed/bootstrap phase.

The highest-risk rule is tenant and organization isolation. Workflow lookup,
version creation, assignment activation, assignment resolution, and rollback
must all enforce owner scope inside the `AgenticWorkflows` context and database
constraints. Controllers, LiveViews, admin UI, widget routes, and future runtime
code must never be the only isolation layer.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

- Refine this existing file in place:
  `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`.
- Make Phase 59 implementation-ready with migrations, schemas, context APIs,
  fixtures, and tests.
- Add `environment` now because it is cheaper and clearer before assignment
  rows exist.
- Use the most scalable assignment model for this and later phases: tie
  assignments to `agentic_assistants` plus owner, assistant surface,
  environment, and rollout scope.
- Do not create a production seed/bootstrap path in Phase 59. The current
  `planned_tool_answer` source bundle can be used in tests, but real seeding
  should wait until compiler/runtime/admin activation boundaries are clearer.
- Persist `pending`, `valid`, and `invalid` workflow versions so compiler
  validation reports and admin review flows have a durable place to land.
  Activation must require `valid` versions only.
- Defer eval gates entirely to Phase 66.
- Model rollback as a new activation history row pointing to a previous
  immutable version, while replacing the prior active assignment in the same
  transaction.
- Defer `Audit` event integration until the admin builder/activation UI phase.
  Phase 59 may include nullable actor fields for future use, but it should not
  emit audit events.
- Require focused tests, migration rollback/migrate checks, and `mix precommit`
  for the full phase.

## Why Phase 59 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 57 and Phase 58 as
complete. Phase 58 explicitly hands off to Phase 59 with this boundary:

- source-bundle and compiler contracts are defined
- JSON Schema files and canonical fixtures exist
- hashes remain placeholders until a later compiler implementation
- import/export packaging is deferred
- persistence should now model workflow definitions, immutable versions, source
  bundles, compiled artifacts, validation reports, and assignments

Phase 60 depends on Phase 59 because custom JSON schemas and edge routing need
a durable workflow-version owner. Phase 61 depends on Phase 59 because runtime
execution must resolve exactly one active workflow version before executing a
compiled contract.

## Phase 57 And Phase 58 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent `type` is mandatory and limited to `text`, `json`, or `tools`.
- Names such as `planner`, `tool_orchestrator`, and `final_answer` are custom
  workflow-authored agent names, not platform roles.
- Backend operations such as context assembly, memory reads, tool execution,
  validation, audit projection, retry, fallback, and approval gates are not
  agents.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is human-readable topology and safe audit context.
- Compiled workflow JSON is the future backend execution artifact.
- Runtime audit must reference workflow versions, never mutable workflow rows.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, and
  hidden reasoning must not be stored in workflow persistence rows, assignment
  metadata, audit metadata, tests, fixtures, logs, or LiveView assigns.

Current canonical source-bundle fixture:

- Mermaid source:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- Sidecar JSON:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- Compiled example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Validation report example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

## Current Project Context

Existing owner and assistant model:

- `Tenants` owns tenant records and tenant widget isolation.
- `Organizations` owns organization records, origins, and many-to-many tenant
  memberships through `organization_tenants`.
- `Assistants` owns role-specific `agentic_assistants`,
  `knowledge_scopes`, and `knowledge_scope_tenants`.
- `Assistants.RuntimeScope` already represents trusted tenant or organization
  runtime scope with `scope_type`, owner IDs, `assistant_id`, role, public IDs,
  and `allowed_tenant_ids`.
- Current tenant assistant role is `tenant_ecommerce`.
- Current organization assistant role is `organization_catalog`.

Existing workflow runtime context:

- `AgenticAssistantPlatformVe.Chat.Workflow` normalizes all workflow contracts
  to `planned_tool_answer`.
- Current planned workflow has a planner JSON attempt, optional native
  read-only tool orchestration, evidence review or terminal decision, and final
  strict JSON answer.
- Current workflow step audit is stored in `chat_turn_workflow_steps` through
  `Chat.WorkflowStep` and `Chat.WorkflowStepStore`, with tenant/organization
  scope checks and safe metadata allowlists.

Phase 59 should add a new bounded context instead of expanding `Chat.Workflow`
or `Assistants` into workflow-builder persistence. Recommended context:

- `AgenticAssistantPlatformVe.AgenticWorkflows`

Recommended schemas:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Workflow`
- `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Assignment`

Recommended helper modules:

- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety` for rejecting or
  sanitizing unsafe JSON/text artifacts before persistence.
- `AgenticAssistantPlatformVe.AgenticWorkflows.OwnerScope` only if the context
  needs a small internal value object to normalize `Tenants.Scope`,
  `Organizations.Organization`, and `Assistants.RuntimeScope`. Do not expose a
  second public runtime-scope abstraction unless it removes real duplication.

## Accepted Design Decisions For Phase 59

- Use one owner scope per workflow definition row: `tenant` or `organization`.
- A tenant or organization may own many workflow definitions.
- Workflow definition keys are unique per owner, not globally unique.
- Workflow versions are immutable append-only snapshots. Do not add update
  functions for artifact-changing fields.
- Workflow versions may be persisted with `pending`, `valid`, or `invalid`
  validation status, but only `valid` versions may be assigned or activated.
- Assignment rows are activation history, not a single mutable pointer.
- Assignments must reference `agentic_assistants`. Owner plus surface alone is
  not enough because future tenant admin, organization admin, reporting, and
  copyable assistant templates need role-specific assistant ownership.
- Exactly one active assignment should exist per owner, assistant, assistant
  surface, environment, and rollout scope.
- Rollback means inserting or activating an assignment that points to a previous
  immutable workflow version and deactivating the prior active assignment in
  the same transaction.
- Add an `environment` field in Phase 59 with conservative values
  `development`, `staging`, and `production`. This avoids a near-term migration
  before rollout gates exist. Do not implement canary rollout behavior yet.
- Add `rollout_scope` as a safe string with default `default`. Later rollout
  phases may use values such as `canary`, cohort IDs, or percentage buckets
  only after a rollout plan.
- Store source/compiled artifacts as JSONB/text snapshots only after safe
  validation in the context. Phase 59 may use existing Phase 58 fixtures for
  tests; it must not implement the compiler.
- Use existing `Audit.JSONSanitizer` or a stricter workflow-specific sanitizer
  for metadata maps that can come from uploaded or generated artifacts.
- Keep nullable creator/reviewer/activator fields only as safe metadata
  placeholders. Do not emit `Audit.Event` rows in Phase 59.
- Do not add admin LiveViews, browser routes, public APIs, runtime execution,
  compiler code, eval gates, or tool grants beyond persistence metadata in this
  phase.

## Prerequisites

- Read and preserve:
  - `AGENTS.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
  - `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`
  - `docs/agentic-workflow-builder-contract.md`
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
  - `docs/security.md`
  - `docs/organization-tenant-model.md`
  - `docs/db-architecture-v1.md`
- Inspect local implementation patterns before editing:
  - `lib/agentic_assistant_platform_ve/tenants.ex`
  - `lib/agentic_assistant_platform_ve/tenants/scope.ex`
  - `lib/agentic_assistant_platform_ve/organizations.ex`
  - `lib/agentic_assistant_platform_ve/assistants.ex`
  - `lib/agentic_assistant_platform_ve/assistants/runtime_scope.ex`
  - `lib/agentic_assistant_platform_ve/chat/workflow.ex`
  - `lib/agentic_assistant_platform_ve/chat/workflow_step_store.ex`
  - `lib/agentic_assistant_platform_ve/audit/json_sanitizer.ex`
  - recent migrations under `priv/repo/migrations/`
- Use official/current Ecto documentation for migration, changeset constraint,
  and `Ecto.Multi` behavior when syntax or API details are uncertain.
- Do not add dependencies.

## Proposed Data Model

### `agentic_workflows`

Owner-scoped mutable workflow definition.

Expected fields:

- `public_id`, unique, prefix `wf_`
- `key`, safe workflow key, for example `planned_tool_answer`
- `name`
- `description`
- `owner_scope_type`, enum `tenant` or `organization`
- `tenant_id`, nullable
- `organization_id`, nullable
- `status`, enum `active`, `disabled`, `archived`
- `metadata`, safe JSONB map
- timestamps

Required constraints and indexes:

- unique `public_id`
- check `owner_scope_type IN ('tenant', 'organization')`
- check exactly one owner:
  - tenant workflows require `tenant_id` and blank `organization_id`
  - organization workflows require `organization_id` and blank `tenant_id`
- check status values
- partial unique index for tenant owner key:
  `tenant_id, key WHERE owner_scope_type = 'tenant'`
- partial unique index for organization owner key:
  `organization_id, key WHERE owner_scope_type = 'organization'`
- indexes for `tenant_id`, `organization_id`, and
  `owner_scope_type, status`

### `agentic_workflow_versions`

Immutable snapshot of a workflow source bundle and compiled-contract artifact.
Persisting invalid versions is intentional: later compiler/admin phases need a
durable validation report for review and correction. Runtime assignment must
still fail closed and only activate `valid` versions.

Expected fields:

- `public_id`, unique, prefix `wfv_`
- `agentic_workflow_id`, required foreign key
- `version_number`, positive integer, unique per workflow
- `version_label`, optional safe label
- `validation_status`, enum `pending`, `valid`, `invalid`
- `mermaid_source`, text snapshot
- `sidecar_json`, safe JSONB snapshot
- `compiled_workflow_json`, safe JSONB snapshot
- `validation_report_json`, safe JSONB snapshot
- `source_manifest`, safe JSONB map
- `graph_hash`, required safe string
- `sidecar_hash`, required safe string
- `compiled_hash`, required safe string
- `hash_status`, enum `placeholder`, `computed`
- `schema_refs`, safe JSONB map or list
- `prompt_refs`, safe JSONB map or list with refs, versions, and hashes only
- `tool_grant_refs`, safe JSONB map or list with refs and side-effect classes
  only
- `model_route_policy`, safe JSONB map
- `context_memory_policy`, safe JSONB map
- `retry_timeout_budget_policy`, safe JSONB map
- `approval_policy`, safe JSONB map
- `compiler_name`
- `compiler_version`
- `compiler_contract_version`
- `created_by_id`, nullable foreign key to `accounts_users`
- `reviewed_by_id`, nullable foreign key to `accounts_users`
- `reviewed_at`, nullable
- `metadata`, safe JSONB map
- timestamps

Required constraints and indexes:

- unique `public_id`
- unique `agentic_workflow_id, version_number`
- check `version_number > 0`
- check `validation_status IN ('pending', 'valid', 'invalid')`
- check `hash_status IN ('placeholder', 'computed')`
- index `agentic_workflow_id, validation_status`
- index `created_by_id` and `reviewed_by_id` if foreign keys are added

Implementation rule:

- Do not expose a general update changeset for artifact fields. If review
  metadata needs to be updated later, create a narrow function or defer review
  persistence to a later phase. Version content itself must remain immutable.

### `agentic_workflow_assignments`

Activation history row for one owner/assistant/surface/environment/rollout
scope.

Expected fields:

- `public_id`, unique, prefix `wfa_`
- `owner_scope_type`, enum `tenant` or `organization`
- `tenant_id`, nullable
- `organization_id`, nullable
- `assistant_id`, required foreign key to `agentic_assistants`
- `agentic_workflow_id`, required foreign key
- `agentic_workflow_version_id`, required foreign key
- `assistant_surface`, enum:
  - `storefront`
  - `organization_catalog`
  - `tenant_admin`
  - `organization_admin`
  - `reporting`
- `environment`, enum `development`, `staging`, `production`
- `rollout_scope`, safe string, default `default`
- `status`, enum `active`, `replaced`, `disabled`
- `activation_reason`, enum `initial`, `upgrade`, `rollback`, `manual`
- `activated_by_id`, nullable foreign key to `accounts_users`
- `activated_at`, required timestamp
- `deactivated_at`, nullable timestamp
- `replaced_by_assignment_id`, nullable self-reference
- `metadata`, safe JSONB map
- timestamps

Required constraints and indexes:

- unique `public_id`
- check owner-scope consistency exactly as workflow definitions do
- check status, assistant surface, environment, and activation reason values
- index owner/surface/environment lookup path:
  `owner_scope_type, assistant_id, assistant_surface, environment, rollout_scope`
- partial unique active tenant assignment:
  `tenant_id, assistant_id, assistant_surface, environment, rollout_scope`
  where `owner_scope_type = 'tenant' AND status = 'active'`
- partial unique active organization assignment:
  `organization_id, assistant_id, assistant_surface, environment, rollout_scope`
  where `owner_scope_type = 'organization' AND status = 'active'`
- index `agentic_workflow_version_id`
- index `agentic_workflow_id`

Context-level validation must ensure:

- assignment owner matches the workflow owner
- assignment owner matches the assistant owner
- workflow version belongs to the assigned workflow
- only `valid` workflow versions can be activated unless an explicit test-only
  or draft mode is added for local fixtures
- tenant `storefront` assignments use a tenant-scoped `tenant_ecommerce`
  assistant
- organization `organization_catalog` assignments use an organization-scoped
  `organization_catalog` assistant
- future `tenant_admin`, `organization_admin`, and `reporting` surfaces are
  persistence enum values only in Phase 59; activation should reject them until
  matching assistant roles exist or the phase explicitly supports them
- cross-owner version activation returns a generic not-found or scope error

## Artifact Safety Contract

Phase 59 stores source-bundle and compiled-contract snapshots but does not
trust them. Treat every artifact as operator-uploaded or compiler-generated
untrusted data until proven safe.

Recommended Phase 59 behavior:

- Allow safe source/compiled metadata from the Phase 58 fixtures.
- Reject, rather than merely redact, obvious unsafe keys in persisted workflow
  artifacts. Examples: `prompt_body`, `raw_prompt`, `raw_message`,
  `transcript`, `provider_request`, `provider_response`, `tool_args`,
  `tool_result`, `authorization`, `token`, `token_digest`, `api_key`,
  `credential`, `secret`, `password`, `hidden_reasoning`,
  `reasoning_content`, and `reasoning_trace`.
- Redact low-risk free-form metadata values only when doing so preserves the
  contract. If redaction would make an execution artifact ambiguous, reject the
  version changeset with a clear safe error.
- Keep prompt metadata limited to IDs, names, versions, sources, and hashes.
- Keep tool metadata limited to grant IDs, tool names, schema versions,
  side-effect classes, approval flags, and safe projection policy names.
- Add explicit tests with unsafe nested maps and lists, not only top-level keys.

## Recommended Context API

The exact names may change if nearby conventions require it, but Phase 59
should implement a small explicit API with these responsibilities:

- `create_workflow(owner_scope, attrs)`
  - accepts `Tenants.Scope`, `Organizations.Organization`, or
    `Assistants.RuntimeScope`
  - inserts an owner-scoped `agentic_workflows` row
- `list_workflows(owner_scope, opts \\ [])`
  - filters by trusted owner scope inside the query
  - supports bounded filters such as `status` and `key`
- `get_workflow(owner_scope, public_id)`
  - returns only owner-matching rows
  - returns nil or `{:error, :not_found}` for cross-owner IDs
- `update_workflow(owner_scope, workflow, attrs)`
  - updates mutable definition metadata only after owner verification
- `create_version(owner_scope, workflow, attrs)`
  - verifies workflow ownership
  - assigns a monotonic version number in a transaction or enforces explicit
    version numbers with a unique constraint
  - persists safe `pending`, `valid`, or `invalid` versions
- `list_versions(owner_scope, workflow, opts \\ [])`
  - lists versions for an owner-scoped workflow, newest first
- `activate_version(runtime_scope, workflow_version, surface, opts \\ [])`
  - requires `Assistants.RuntimeScope`
  - requires `validation_status: "valid"`
  - inserts a new active assignment and replaces the previous active assignment
    in one `Ecto.Multi`
- `resolve_active_version(runtime_scope, surface, environment, opts \\ [])`
  - returns the active assignment with workflow/version preloaded, or a safe
    not-found/inactive error
- `rollback_to_version(runtime_scope, workflow_version, surface, opts \\ [])`
  - reuses the activation path with `activation_reason: "rollback"`

All functions must keep cross-owner failures generic. Do not expose whether a
workflow, version, assistant, or assignment exists under a different owner.

## Planned Outputs

Phase 59 should create or update:

- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `priv/repo/migrations/*_create_agentic_workflow_persistence.exs`
- `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/workflow.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/assignment.ex`
- `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`
- `test/support/fixtures/agentic_workflows_fixtures.ex`
- `test/support/data_case.ex`, only to import new fixtures
- `docs/agent-context.md`, to add the Phase 59 contract and plan to the
  Agentic Workflow Builder context map
- `docs/plans/agentic-workflow-builder-roadmap.md`, only to mark Phase 59
  complete after implementation and validation

Use `mix ecto.gen.migration create_agentic_workflow_persistence` to create the
migration file.

## Non-Goals

- No runtime compiler.
- No Mix task for compiling source bundles.
- No execution of compiled workflow JSON.
- No replacement of `Chat.Workflow.normalize_contract/1`.
- No runtime selection of workflow assignments in chat turns unless explicitly
  limited to a safe read-only resolver test.
- No production seed/bootstrap task for `planned_tool_answer`.
- No admin LiveView builder, upload UI, preview UI, diff UI, or activation UI.
- No browser-visible workflow config.
- No public API endpoints.
- No schema-routing builder.
- No custom JSON type builder.
- No tool registry implementation.
- No side-effecting tools.
- No eval gate enforcement.
- No `Audit.Event` integration or operator audit feed changes.
- No canary rollout behavior beyond the persistence fields needed later.
- No prompt-body editor.
- No storage of raw prompts, raw customer messages, raw provider payloads, raw
  tool payloads, credentials, tokens, token digests, authorization headers, or
  hidden reasoning.

## Sprint 1: Persistence Contract And Migration Design

**Goal**: Lock the data contract before writing Ecto schemas and context APIs.

**Commit**: `docs: define workflow persistence contract`

**Demo/Validation**:

- A reviewer can explain the difference between workflow definition, workflow
  version, and assignment.
- The document states that workflow versions are immutable.
- The document states that assignment rows are activation history and rollback
  means reassignment.
- The document states all sensitive payload classes that are forbidden from
  persistence.

### Task 1.1: Create the Phase 59 persistence contract document

- **Location**:
  - `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- **Description**: Create a focused contract document for the Phase 59 data
  model and context API. Link to the Phase 57 contract, Phase 58 compiler
  contract, and roadmap.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Defines `agentic_workflows`, `agentic_workflow_versions`, and
    `agentic_workflow_assignments`.
  - States that workflow rows are mutable owner-scoped definitions.
  - States that workflow version rows are immutable snapshots.
  - States that assignments are activation history rows.
  - States rollback is reassignment to a prior immutable version.
  - States prompt bodies and raw runtime payloads are forbidden.
- **Validation**:
  - Proofread against `docs/plans/agentic-workflow-builder-roadmap.md`.
  - Confirm it does not claim a compiler, runtime engine, or admin UI exists.

### Task 1.2: Finalize table names, public IDs, enums, and constraints

- **Location**:
  - `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
  - `priv/repo/migrations/*_create_agentic_workflow_persistence.exs`
- **Description**: Convert the proposed data model above into a precise
  migration contract before adding schemas.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Uses table names from the proposed model unless a local naming conflict is
    found.
  - Uses public ID prefixes `wf_`, `wfv_`, and `wfa_`.
  - Uses check constraints for owner scope, status, surface, environment,
    activation reason, and positive version numbers.
  - Uses partial unique indexes for owner-scoped workflow keys.
  - Uses partial unique indexes for exactly one active assignment per owner,
    assistant, surface, environment, and rollout scope.
  - Documents why `environment` and `rollout_scope` exist even though rollout
    behavior is deferred.
- **Validation**:
  - Review nearby migrations:
    `20260614183230_create_organizations_and_memberships.exs` and
    `20260614185621_create_agentic_assistants_and_knowledge_scopes.exs`.
  - Confirm constraint names are explicit and diagnosable.

### Task 1.3: Define context API contract

- **Location**:
  - `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- **Description**: Specify the functions Phase 59 should implement and the
  scope guarantees each function must enforce.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Specifies owner-scoped creation/list/get functions for workflows.
  - Specifies append-only version creation.
  - Specifies active assignment activation and rollback functions using
    `Ecto.Multi`.
  - Specifies active assignment resolution from `Assistants.RuntimeScope`.
  - Specifies generic not-found behavior for cross-owner resources.
  - Specifies safe metadata sanitization and rejection rules.
- **Validation**:
  - Compare API shape with `Tenants`, `Organizations`, `Assistants`, and
    `Chat.WorkflowStepStore`.

## Sprint 2: Migrations And Schemas

**Goal**: Add database persistence and Ecto schemas with durable constraints,
without runtime behavior changes.

**Commit**: `feat: add agentic workflow persistence schema`

**Demo/Validation**:

- `mix ecto.migrate` creates the workflow persistence tables.
- Ecto changesets reject mixed owners, invalid statuses, invalid surfaces,
  invalid environments, invalid version numbers, and unsafe metadata.
- Artifact safety tests reject nested prompt bodies, provider payloads, tool
  payloads, tokens, credentials, and hidden reasoning.
- Unique constraints prevent duplicate owner workflow keys and duplicate active
  assignments.

### Task 2.1: Generate and implement the migration

- **Location**:
  - `priv/repo/migrations/*_create_agentic_workflow_persistence.exs`
- **Description**: Add the three workflow persistence tables with constraints,
  foreign keys, JSONB defaults, partial unique indexes, and lookup indexes.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Migration is additive and reversible through `change/0` unless a specific
    operation requires `up/0` and `down/0`.
  - Does not backfill existing chat rows or widget settings.
  - Does not add columns to hot runtime tables in this phase.
  - Foreign key delete behavior is deliberate. Prefer deleting dependent
    versions/assignments when a workflow is deleted, but do not delete tenants,
    organizations, or assistants through workflow rows.
  - Assignment partial unique indexes match the planned resolver predicates.
- **Validation**:
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1`
  - `mix ecto.migrate`

### Task 2.2: Add workflow definition schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow.ex`
- **Description**: Add the Ecto schema and changesets for owner-scoped workflow
  definitions.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Generates `wf_` public IDs.
  - Validates owner scope exactly one of tenant or organization.
  - Validates key/name/status/metadata.
  - Mirrors DB constraints with changeset validations and
    `unique_constraint/3`, `foreign_key_constraint/2`, and
    `check_constraint/3`.
  - Exposes create/update changesets only for workflow definition fields, not
    version artifact fields.
- **Validation**:
  - Focused tests in `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`.

### Task 2.3: Add immutable workflow version schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
- **Description**: Add the Ecto schema and create-only changeset for workflow
  version snapshots.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Generates `wfv_` public IDs.
  - Requires a workflow, positive version number, validation status, artifact
    fields, hashes, compiler metadata, and safe policy metadata.
  - Validates JSON/map fields are maps or lists as appropriate.
  - Rejects sensitive metadata keys and hidden-reasoning keys.
  - Does not expose a broad update changeset for artifact fields.
  - Uses DB unique and check constraints in the changeset.
- **Validation**:
  - Tests prove duplicate version numbers are rejected.
  - Tests prove unsafe metadata keys are rejected or sanitized according to the
    contract.

### Task 2.4: Add assignment schema

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/assignment.ex`
- **Description**: Add the Ecto schema and changesets for activation history
  assignments.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Generates `wfa_` public IDs.
  - Validates owner scope exactly one of tenant or organization.
  - Validates assistant surface, environment, rollout scope, status, activation
    reason, and metadata.
  - Requires `assistant_id`, `agentic_workflow_id`, and
    `agentic_workflow_version_id`.
  - Uses unique constraints for the active-assignment partial indexes.
  - Supports marking prior assignments as `replaced` with `deactivated_at` and
    `replaced_by_assignment_id`.
- **Validation**:
  - Tests prove only one active assignment can exist for the same owner,
    assistant, surface, environment, and rollout scope.

### Task 2.5: Add artifact safety helper

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`
- **Description**: Add a small deterministic helper used by workflow version
  changesets/context functions to reject unsafe source, compiled, validation,
  and metadata artifacts before persistence.
- **Dependencies**: Tasks 2.2 and 2.3.
- **Acceptance Criteria**:
  - Rejects sensitive keys recursively in maps and lists.
  - Rejects hidden-reasoning keys recursively.
  - Allows known-safe Phase 58 fixture shapes.
  - Produces safe changeset errors that do not echo the unsafe value.
  - Does not attempt semantic compiler validation; Phase 61 owns compiler
    execution semantics.
  - Does not add dependencies.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`
  - Fixture-based tests in `agentic_workflows_test.exs` prove Phase 58 examples
    can be persisted safely.

## Sprint 3: Context API, Scope Enforcement, And Fixtures

**Goal**: Add a small context API that creates, versions, activates, resolves,
and rolls back workflow assignments safely.

**Commit**: `feat: add scoped agentic workflow assignment API`

**Demo/Validation**:

- Tests can create tenant and organization workflows.
- Tests can append versions.
- Tests can activate one version for a tenant storefront assistant and one
  version for an organization catalog assistant.
- Tests can resolve the active version from `Assistants.RuntimeScope`.
- Tests prove cross-owner activation and resolution fail.
- Tests prove rollback points the active assignment back to a prior immutable
  version.

### Task 3.1: Add fixtures

- **Location**:
  - `test/support/fixtures/agentic_workflows_fixtures.ex`
  - `test/support/data_case.ex`
- **Description**: Add test helpers that create valid workflow definitions,
  versions, and assignments through public context functions.
- **Dependencies**: Sprint 2, including Task 2.5.
- **Acceptance Criteria**:
  - Fixture helpers support tenant and organization owners.
  - Fixture helpers can load the Phase 58 `planned_tool_answer` example files
    as safe version artifacts.
  - `DataCase` imports the fixtures.
  - Fixtures do not bypass context scope checks except for minimal low-level
    schema tests where direct changesets are appropriate.
- **Validation**:
  - New context tests compile and use fixtures without warnings.

### Task 3.2: Add owner-scoped workflow functions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Implement workflow creation, list, get, and update functions
  that require trusted tenant scope, organization struct, or runtime scope.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Supports tenant workflow creation from `Tenants.Scope` or
    `Assistants.RuntimeScope` with `scope_type: "tenant"`.
  - Supports organization workflow creation from `Organizations.Organization`
    or `Assistants.RuntimeScope` with `scope_type: "organization"`.
  - Lists workflows only for the requested owner.
  - Gets workflow by public ID only inside the owner scope.
  - Duplicate key errors are surfaced through changesets.
  - Cross-owner IDs return `nil`, `{:error, :not_found}`, or a consistent
    generic scope error without leaking the other owner.
- **Validation**:
  - Context tests for tenant and organization ownership.

### Task 3.3: Add append-only version creation

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
- **Description**: Implement `create_version/3` or equivalent through the
  owner-scoped workflow, with version number assignment and artifact safety
  checks.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Requires the caller to pass the owner scope and a workflow owned by that
    scope.
  - Assigns the next version number inside a transaction or accepts an explicit
    version number with a unique constraint.
  - Stores Phase 58 fixture artifacts safely.
  - Rejects unsafe artifacts through `ArtifactSafety` before insert.
  - May persist `pending`, `valid`, and `invalid` statuses.
  - Requires `valid` status for any later activation.
  - Does not update existing version artifact fields.
- **Validation**:
  - Tests for version number uniqueness, append-only behavior, and artifact
    safety.

### Task 3.4: Add activation and resolution

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Implement active assignment activation and resolver
  functions.
- **Dependencies**: Tasks 3.2 and 3.3.
- **Acceptance Criteria**:
  - `activate_version/5` or equivalent accepts trusted runtime scope,
    workflow version, assistant surface, environment, and metadata.
  - Uses `Ecto.Multi` to mark previous active assignment as `replaced` and
    insert the new active assignment.
  - Uses row locks or unique constraints to handle concurrent activation
    safely.
  - Verifies workflow owner, version owner, and assistant owner match the
    runtime scope.
  - Verifies the workflow version has `validation_status: "valid"`.
  - Supports tenant `storefront` and organization `organization_catalog`
    surfaces in Phase 59.
  - Rejects future surfaces such as `tenant_admin`, `organization_admin`, and
    `reporting` until matching assistant roles exist.
  - `resolve_active_version/3` or equivalent accepts `Assistants.RuntimeScope`,
    surface, and environment, and returns exactly one active version or a safe
    error.
  - Resolver predicates match assignment indexes.
- **Validation**:
  - Tests for tenant storefront resolution.
  - Tests for organization catalog resolution.
  - Tests for no active assignment.
  - Tests for cross-owner assignment attempts.
  - Tests for invalid-version activation rejection.

### Task 3.5: Add rollback helper

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Implement rollback as a specialized activation that targets
  a prior valid version.
- **Dependencies**: Task 3.4.
- **Acceptance Criteria**:
  - Rollback creates a new active assignment row or reuses the activation path
    with `activation_reason: "rollback"`.
  - Previous active assignment is marked `replaced`.
  - The target version must belong to the same owner/workflow and be valid.
  - Rollback metadata stores only safe IDs, version numbers, reason, and
    operator/action metadata.
- **Validation**:
  - Tests prove active resolution points to version 2, then rollback points to
    version 1.
  - Tests prove rollback to another owner's version fails.

## Sprint 4: Documentation Updates And Phase Handoff

**Goal**: Make the new persistence layer discoverable for later Phase 60 and
Phase 61 planning.

**Commit**: `docs: document workflow persistence phase handoff`

**Demo/Validation**:

- Future agents can find the persistence contract from `docs/agent-context.md`.
- The roadmap can be marked complete only after tests and precommit pass.
- Phase 60 has clear inputs for schema routing and custom JSON type storage.
- Phase 61 has clear inputs for active assignment resolution.

### Task 4.1: Update agent context map

- **Location**:
  - `docs/agent-context.md`
- **Description**: Add the Phase 59 contract and child plan to the Agentic
  Workflow Builder task-specific context list.
- **Dependencies**: Sprints 1 through 3.
- **Acceptance Criteria**:
  - Adds `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`.
  - Adds `docs/agentic-workflow-persistence-versioning-assignment-contract.md`.
  - Does not remove Phase 57 or Phase 58 references.
- **Validation**:
  - Proofread updated links.

### Task 4.2: Update roadmap completion notes

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: After implementation and validation, mark Phase 59 as
  complete and summarize outputs.
- **Dependencies**: Sprints 1 through 3 and successful validation.
- **Acceptance Criteria**:
  - Keeps Phase 60 as the next planned phase.
  - Lists created tables, context modules, tests, and contract doc.
  - Records that runtime compiler/execution remains deferred.
  - Records any deviations from this plan, especially around environment or
    rollout fields.
- **Validation**:
  - Proofread against this plan and the implementation diff.

### Task 4.3: Handoff notes for Phase 60 and Phase 61

- **Location**:
  - `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Add concise later-phase handoff notes.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Phase 60 handoff explains where custom JSON schema refs and safe schema
    hashes should attach to workflow versions.
  - Phase 61 handoff explains that runtime execution must resolve an active
    assignment before reading compiled workflow JSON.
  - Notes that Phase 59 does not prove parity with current runtime; Phase 67
    still owns migration/parity proof.
- **Validation**:
  - Review for no claims of runtime behavior changes.

## Testing Strategy

Focused tests:

- `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `mix test test/agentic_assistant_platform_ve/assistants/runtime_scope_test.exs`
  if runtime-scope integration changes
- `mix test test/agentic_assistant_platform_ve/assistants_test.exs` if
  assistant ownership validation is touched

Migration checks:

- `mix ecto.migrate`
- `mix ecto.rollback --step 1`
- `mix ecto.migrate`

Final gate:

- `mix precommit`

Security-specific test cases:

- Mixed tenant/organization owner changesets are rejected.
- Cross-owner workflow lookup returns generic not found.
- Cross-owner version activation is rejected.
- Cross-owner rollback is rejected.
- Duplicate active assignments are rejected by context and database unique
  constraints.
- Unsafe metadata keys such as prompt body, provider request, provider
  response, authorization, token, digest, credential, transcript, raw tool
  result, and hidden reasoning are rejected or sanitized according to the
  contract.

## Potential Risks And Gotchas

- **Assignment uniqueness races**: two operators could activate versions for
  the same owner/surface/environment at the same time. Mitigate with
  transaction boundaries, active-row locking where available, and partial unique
  indexes as the final guard.
- **Version immutability drift**: adding update functions for convenience would
  weaken auditability. Keep version artifact fields create-only.
- **Owner mismatch across workflow, version, assignment, and assistant**:
  database constraints cannot check cross-table ownership. Context functions
  must validate these relationships before insert.
- **Raw prompt or payload leakage through JSONB artifacts**: Phase 58 examples
  are safe, but future imports may not be. Add explicit safe metadata checks
  before persistence and tests for rejected keys.
- **Environment semantics too early**: fields are needed for future rollout
  gates, but behavior is not. Store `environment` and `rollout_scope`; do not
  implement canary behavior or production rollout policy in Phase 59.
- **Runtime coupling too early**: active assignment resolution can be tested,
  but chat runtime should not start executing persisted workflows until Phase
  61 or Phase 67.
- **Table naming confusion with `Chat.Workflow`**: keep persistence in
  `AgenticWorkflows` to avoid mixing static chat workflow helpers with builder
  definitions.

## Rollback Plan

Before production use:

- Code rollback plus migration rollback is sufficient because no runtime code
  should depend on these tables yet.
- If the migration has been applied with no production data, rollback with
  `mix ecto.rollback --step 1`.

After data exists:

- Do not drop tables until exported or deemed disposable.
- Disable runtime use by not wiring assignment resolution into chat execution.
- Deactivate assignment rows instead of deleting them.
- Keep immutable workflow versions for audit until an explicit data retention
  or cleanup plan exists.

## Review Gate For Phase Completion

- **Behavior**: no runtime chat behavior changed unless explicitly called out.
- **Data model**: owner, version, assignment, and uniqueness constraints match
  the roadmap.
- **Tenant/organization isolation**: context APIs require trusted scopes and
  tests prove cross-owner access fails.
- **Security/privacy**: no raw prompts, customer messages, provider payloads,
  tool payloads, credentials, tokens, digests, authorization headers, or hidden
  reasoning are stored or logged.
- **Migration safety**: changes are additive, reversible, indexed for planned
  lookups, and avoid backfills.
- **Tests**: focused context/schema tests pass, migration rollback/migrate
  passes, and `mix precommit` passes.
- **Handoff**: `docs/agent-context.md` and the roadmap point future agents to
  the Phase 59 contract and outputs.
