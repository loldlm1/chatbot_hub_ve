# Agentic Workflow Persistence, Versioning, And Assignment Contract

Generated: 2026-07-01

This document is the Phase 59 persistence contract for the Agentic Workflow
Builder. It turns the Phase 57 architecture vocabulary and Phase 58
source-bundle/compiler contract into durable database and context API rules.

Phase 59 is implementation-ready for persistence, Ecto schemas, context APIs,
fixtures, and tests. It does not implement the runtime compiler, executable
workflow engine, admin builder UI, production bootstrap seed, eval gate, or
audit-event integration.

## Inputs

Read these documents before changing the implementation:

- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/security.md`
- `docs/organization-tenant-model.md`
- `docs/db-architecture-v1.md`

Phase 59 must preserve these settled decisions:

- `Agent` means one LLM attempt definition.
- Agent type is limited to `text`, `json`, or `tools`.
- Backend operations are not agents.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Compiled workflow JSON is the future backend execution artifact.
- Runtime audit must reference immutable workflow versions, not mutable
  workflow rows.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw messages, raw provider payloads, raw tool payloads,
  credentials, tokens, token digests, authorization headers, and hidden
  reasoning are forbidden in workflow persistence.

## Scope

Phase 59 owns:

- owner-scoped workflow definitions
- immutable workflow versions
- persisted source-bundle and compiled-contract snapshots
- assignment activation history
- active assignment resolution by owner, assistant, assistant surface,
  environment, and rollout scope
- rollback as reassignment to a previous immutable version

Phase 59 does not own:

- compiler implementation
- runtime execution of compiled workflow JSON
- chat runtime migration to persisted workflow assignments
- admin upload, preview, diff, activation, or rollback UI
- public or browser-visible workflow APIs
- production seeding of `planned_tool_answer`
- eval gate enforcement
- `Audit.Event` emission for workflow actions

## Context Boundary

Add a new bounded context:

- `AgenticAssistantPlatformVe.AgenticWorkflows`

Recommended schemas:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Workflow`
- `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Assignment`

Recommended helper:

- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety`

Do not expand `Chat.Workflow` into the builder persistence layer.
`Chat.Workflow` remains the current static runtime helper until later runtime
migration phases deliberately wire persisted assignments into execution.

## Phase 59 Implementation Output

Implemented on 2026-07-01:

- Migration:
  `priv/repo/migrations/20260701195838_create_agentic_workflow_persistence.exs`
- Public context:
  `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- Schemas and helper modules:
  - `AgenticAssistantPlatformVe.AgenticWorkflows.Workflow`
  - `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion`
  - `AgenticAssistantPlatformVe.AgenticWorkflows.Assignment`
  - `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety`
- Fixtures:
  `test/support/fixtures/agentic_workflows_fixtures.ex`
- Focused tests:
  - `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`

The implementation exposes owner-scoped workflow CRUD, append-only version
creation, assignment activation, active assignment resolution, and rollback as
reassignment. It intentionally does not wire persisted assignments into
`Chat.Workflow` execution, does not seed `planned_tool_answer`, does not emit
`Audit.Event` rows, and does not implement compiler or eval behavior.

`environment` and `rollout_scope` are persistence fields only in Phase 59.
Later rollout phases may define staging, production, canary, cohort, or
percentage semantics without changing the owner/assistant/version assignment
shape.

## Owner Scope Rules

Workflow definitions are owned by exactly one security boundary:

- tenant
- organization

Every private query must filter by trusted owner scope inside
`AgenticWorkflows`. Controllers, LiveViews, widget routes, params, and future
admin forms must never be the only isolation layer.

Accepted caller scopes:

- `AgenticAssistantPlatformVe.Tenants.Scope`
- `AgenticAssistantPlatformVe.Organizations.Organization`
- `AgenticAssistantPlatformVe.Assistants.RuntimeScope`

Cross-owner lookups, activation attempts, and rollback attempts must return a
generic not-found or scope error. They must not reveal whether the requested
workflow, version, assistant, or assignment exists under another owner.

## Data Model

### `agentic_workflows`

Mutable owner-scoped workflow definition.

Expected fields:

- `public_id`, unique, prefix `wf_`
- `key`, safe workflow key, for example `planned_tool_answer`
- `name`
- `description`
- `owner_scope_type`, enum `tenant`, `organization`
- `tenant_id`, nullable
- `organization_id`, nullable
- `status`, enum `active`, `disabled`, `archived`
- `metadata`, JSONB map
- timestamps

Required constraints and indexes:

- unique `public_id`
- owner-scope check:
  - tenant workflow requires `tenant_id` and blank `organization_id`
  - organization workflow requires `organization_id` and blank `tenant_id`
- status check
- owner-scope type check
- partial unique index on `tenant_id, key` for tenant workflows
- partial unique index on `organization_id, key` for organization workflows
- lookup indexes on `tenant_id`, `organization_id`, and
  `owner_scope_type, status`

Workflow definition rows may be updated for mutable metadata such as name,
description, status, and safe metadata. They must not contain version artifact
fields.

### `agentic_workflow_versions`

Immutable source-bundle and compiled-contract snapshot for one workflow.

Persisting invalid versions is intentional. Later compiler/admin phases need a
durable validation report for review and correction. Activation must fail
closed and require `validation_status = 'valid'`.

Expected fields:

- `public_id`, unique, prefix `wfv_`
- `agentic_workflow_id`, required foreign key
- `version_number`, positive integer, unique per workflow
- `version_label`, nullable safe label
- `validation_status`, enum `pending`, `valid`, `invalid`
- `mermaid_source`, text snapshot
- `sidecar_json`, safe JSONB snapshot
- `compiled_workflow_json`, safe JSONB snapshot
- `validation_report_json`, safe JSONB snapshot
- `source_manifest`, safe JSONB map
- `graph_hash`, safe string
- `sidecar_hash`, safe string
- `compiled_hash`, safe string
- `hash_status`, enum `placeholder`, `computed`
- `schema_refs`, safe JSONB list
- `prompt_refs`, safe JSONB list containing refs, versions, sources, and
  hashes only
- `tool_grant_refs`, safe JSONB list containing refs, schema versions,
  side-effect classes, and approval flags only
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
- indexes for actor foreign keys if added

Implementation rules:

- Provide a create-only changeset for version artifacts.
- Do not provide a general update changeset for version artifact fields.
- If later review metadata needs mutation, add a narrow review-only function in
  a later phase.
- Use database constraints and Ecto changeset constraint handlers together.

### `agentic_workflow_assignments`

Activation history row for one owner, assistant, assistant surface,
environment, and rollout scope.

Expected fields:

- `public_id`, unique, prefix `wfa_`
- `owner_scope_type`, enum `tenant`, `organization`
- `tenant_id`, nullable
- `organization_id`, nullable
- `assistant_id`, required foreign key to `agentic_assistants`
- `agentic_workflow_id`, required foreign key
- `agentic_workflow_version_id`, required foreign key
- `assistant_surface`, enum `storefront`, `organization_catalog`,
  `tenant_admin`, `organization_admin`, `reporting`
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
- owner-scope check matching workflow definitions
- status check
- assistant surface check
- environment check
- activation reason check
- lookup index on
  `owner_scope_type, assistant_id, assistant_surface, environment, rollout_scope`
- partial unique active tenant assignment on
  `tenant_id, assistant_id, assistant_surface, environment, rollout_scope`
  where `owner_scope_type = 'tenant' AND status = 'active'`
- partial unique active organization assignment on
  `organization_id, assistant_id, assistant_surface, environment, rollout_scope`
  where `owner_scope_type = 'organization' AND status = 'active'`
- index `agentic_workflow_id`
- index `agentic_workflow_version_id`

Assignments must reference `agentic_assistants`. Owner plus surface is not
enough for later tenant admin, organization admin, reporting, and template-copy
workflows.

## Activation Rules

Activation must use `Assistants.RuntimeScope`.

Phase 59 supports activation for:

- tenant runtime scope + `storefront` surface + tenant-scoped
  `tenant_ecommerce` assistant
- organization runtime scope + `organization_catalog` surface +
  organization-scoped `organization_catalog` assistant

Phase 59 may persist enum values for `tenant_admin`, `organization_admin`, and
`reporting`, but activation should reject those surfaces until matching
assistant roles and workflow contracts exist.

Activation must verify:

- runtime scope owner matches workflow owner
- runtime scope assistant matches assignment assistant
- workflow version belongs to the workflow
- workflow version has `validation_status = 'valid'`
- workflow definition is active
- assistant is active
- owner is active

Activation must run in one `Ecto.Multi`:

1. Lock or select the existing active assignment for the same owner,
   assistant, surface, environment, and rollout scope.
2. Mark the existing active assignment as `replaced` with `deactivated_at`.
3. Insert a new active assignment row.
4. Link the old row to the new row through `replaced_by_assignment_id` when
   practical.

Partial unique indexes are the final concurrency guard. Context code should
handle unique constraint failures safely.

## Rollback Rules

Rollback is activation with `activation_reason = 'rollback'`.

Rollback must:

- target an existing valid workflow version
- verify the target version belongs to the same workflow and owner
- replace the current active assignment in the same transaction
- store only safe rollback metadata such as version number, public IDs, reason,
  environment, rollout scope, and actor ID

Rollback must not mutate workflow version artifacts.

## Artifact Safety

Phase 59 stores source-bundle and compiled-contract snapshots. It does not
trust them.

The context must reject unsafe artifact keys recursively before persistence.
Examples of forbidden keys:

- `prompt_body`
- `raw_prompt`
- `raw_message`
- `transcript`
- `provider_request`
- `provider_response`
- `tool_args`
- `tool_result`
- `authorization`
- `token`
- `token_digest`
- `api_key`
- `credential`
- `secret`
- `password`
- `hidden_reasoning`
- `reasoning_content`
- `reasoning_trace`

Prompt metadata may store refs, versions, sources, and hashes only. Tool
metadata may store grant IDs, tool names, schema versions, side-effect classes,
approval flags, and projection policy names only.

If redaction would make an execution artifact ambiguous, reject the changeset
instead of storing a modified artifact.

## Context API Contract

Recommended public functions:

- `create_workflow(owner_scope, attrs)`
- `list_workflows(owner_scope, opts \\ [])`
- `get_workflow(owner_scope, public_id)`
- `update_workflow(owner_scope, workflow, attrs)`
- `create_version(owner_scope, workflow, attrs)`
- `list_versions(owner_scope, workflow, opts \\ [])`
- `activate_version(runtime_scope, workflow_version, surface, opts \\ [])`
- `resolve_active_version(runtime_scope, surface, environment, opts \\ [])`
- `rollback_to_version(runtime_scope, workflow_version, surface, opts \\ [])`

Implementation requirements:

- accept trusted owner scopes only
- keep owner filters inside the context query functions
- use `Ecto.Multi` for version-number assignment, activation, and rollback
  when multiple database operations must be atomic
- convert database constraint failures into changeset or safe domain errors
- avoid unbounded list queries
- do not emit audit events in Phase 59
- do not call LLM providers, e-commerce providers, or tool executors

## Test Requirements

Focused tests should cover:

- tenant workflow creation and lookup
- organization workflow creation and lookup
- cross-owner lookup returning generic not found
- duplicate workflow keys rejected per owner
- valid, pending, and invalid version persistence
- invalid and pending versions cannot activate
- version numbers are unique per workflow
- unsafe artifact keys are rejected recursively
- tenant storefront activation and resolution
- organization catalog activation and resolution
- duplicate active assignments rejected
- rollback points active resolution to a prior immutable version
- rollback to another owner's version fails

Required validation:

- `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`
- `mix ecto.migrate`
- `mix ecto.rollback --step 1`
- `mix ecto.migrate`
- `mix precommit`

## Later-Phase Handoff

Phase 60 should attach custom JSON schema definitions, schema refs, and schema
hashes to workflow versions without changing assignment ownership rules. The
Phase 59 fields `schema_refs`, `prompt_refs`, `tool_grant_refs`,
`compiled_workflow_json`, and `validation_report_json` are the safe attachment
points for schema-routing metadata, schema hashes, and compiler validation
reports.

Phase 61 must resolve an active assignment before reading compiled workflow
JSON. It must not execute a mutable workflow definition row. Runtime execution
should use `resolve_active_version/4`, then read the resolved immutable
`agentic_workflow_version_id` and `compiled_workflow_json`.

Phase 61 adds an optional runtime loader and executable graph engine for
shadow parity, fake-provider validation, and tests only. The default live chat
path remains the static `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow`
runtime until a later migration phase explicitly flips adoption.

Production seeding, rollout gates, and default chat execution through persisted
assignments remain deferred. Phase 67 owns current-runtime parity adoption and
any production or staging bootstrap that would make persisted assignments the
live execution source.

Phase 64 should build admin upload, preview, diff, activation, and rollback UI
against this context. That phase should also add `Audit.Event` integration for
operator-visible workflow actions.

Phase 66 owns eval gates. Phase 59 stores activation fields that make later
gates possible, but it must not block activation on eval reports.

Phase 67 owns current-runtime parity and any production/staging bootstrap of
the `planned_tool_answer` workflow. Phase 59 proves persistence and resolver
behavior only; it does not prove behavioral parity with the current static
chat runtime.

## Rollback And Deployment Notes

The migration is additive. Before production data exists, a code rollback plus
`mix ecto.rollback --step 1` is sufficient.

After data exists:

- disable runtime usage by not wiring assignment resolution into chat execution
- deactivate assignment rows instead of deleting them
- keep immutable workflow versions for audit until a retention plan exists
- do not drop tables without an explicit export or cleanup plan
