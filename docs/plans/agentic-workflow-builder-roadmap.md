# Agentic Workflow Builder Roadmap

Generated: 2026-07-01

This roadmap defines the platform path from the current static
`planned_tool_answer` runtime toward a versioned Agentic Workflow Builder. It
is intentionally an index document only. Each child phase below should become
its own atomic planner plan under `docs/archive/` before implementation starts.

## Purpose

The builder should let platform operators and future agent engineers design,
version, simulate, audit, and activate agentic workflows from a readable graph
source. The core authoring artifact should be a Mermaid graph plus sidecar JSON
metadata, compiled into a validated backend execution contract.

The feature is not only a configurable storefront assistant. It is a platform
capability for multiple assistant surfaces:

- tenant storefront assistants
- organization catalog assistants
- future tenant admin assistants
- future organization admin assistants
- future document, reporting, mailer, and CRUD-oriented assistants

The current storefront workflow remains the first production template, but the
architecture should not hard-code `planner` or `planned_tool_answer` as the
only valid shape.

## Core Decisions

### Ownership Model

Organizations and tenants should be able to own many agentic workflows.

The scalable model is:

- `tenant` has many workflow definitions.
- `organization` has many workflow definitions.
- each workflow has many immutable versions.
- each assistant surface has one active workflow assignment per environment or
  rollout scope.
- activation points reference a workflow version, not a mutable workflow row.

This avoids the earlier limitation of "one organization or tenant has one
agentic workflow" while preserving a clean runtime rule: a request resolves to
exactly one active workflow version for its authenticated assistant surface.

Expected assignment examples:

- tenant `A` storefront assistant -> workflow `storefront_sales_v3`, version 12
- tenant `A` admin assistant -> workflow `tenant_admin_ops_v1`, version 2
- organization `M` catalog assistant -> workflow `org_catalog_router_v1`,
  version 6
- organization `M` reporting assistant -> workflow `org_reporting_v1`,
  version 1

### Agent Definition

An `Agent` is one LLM attempt definition.

Agent type should remain narrow and mandatory:

| Type | Meaning |
| --- | --- |
| `text` | LLM attempt returns text that is validated by the platform for that node. |
| `json` | LLM attempt returns strict structured JSON validated against a workflow-owned schema. |
| `tools` | LLM attempt returns provider tool calls or tool-selection intent. Actual tool execution remains backend-owned. |

Names such as `planner`, `final_answer`, `tool_selector`, `evidence_reviewer`,
or `router` are custom agent names only, not global agent types or platform
roles. They may describe the intended duty of one LLM attempt, but the runtime
must treat them as workflow-authored identifiers.

Backend operations are not agents. Tool execution, context assembly, memory
read/write, validation, retry, fallback, audit, approval, and budget guards are
workflow operations, policies, or guard nodes. They can appear in the graph, but
they are not LLM attempts.

### Agent Bindings

Each agent version may bind:

- prompt refs and versions
- output schema refs and versions, required for `json`
- tool grants, required for `tools`
- model route policy
- context input contract
- retry policy
- timeout and token budget
- safe audit retention policy

System prompts can be app-managed, but prompt bodies must be treated as
sensitive operational content. Audit rows, traces, manifests, eval reports,
LiveView assigns, browser payloads, and logs should store only safe metadata
such as IDs, versions, hashes, owners, token estimates, and selected/omitted
reasons. If the builder later allows prompt-body editing, that surface needs its
own authorization, retention, redaction, and review plan.

### JSON Schema Routing

Custom JSON types are a first-class requirement.

For a `json` agent, the builder must let the workflow author create or select
the strict JSON output schema. That schema becomes part of the graph contract,
not an implementation detail hidden inside a prompt.

The schema defines:

- fields and required fields
- enums and bounds
- parse and validation rules
- edge conditions
- output fields that can be passed to downstream agents
- audit-safe output projections
- terminal states

This directly covers workflows where one LLM attempt decides the next LLM
attempt. For example, the current storefront assistant pattern can be expressed
as:

- `agent_planner` has type `json`.
- its schema includes `turn_action`.
- allowed `turn_action` values include `answer_now`, `tool_assessment`,
  `final_answer`, `needs_clarification`, and `capability_gap`.
- graph edges reference schema predicates such as
  `agent_planner.turn_action == "tool_assessment"`.
- downstream agents declare which fields they consume from the planner output.

The important rule is that routing must be schema-driven, not prompt-prose
driven.

### Source Of Truth

Use a source bundle:

- Mermaid graph for human-readable topology.
- Sidecar JSON metadata for execution details Mermaid cannot safely express.
- Compiled workflow JSON for backend execution.

Mermaid alone should not be the execution source of truth because it is too
lossy for schemas, prompt versions, tool grants, route policy, security
classes, and rollout metadata. The source bundle should be the editable
contract, and the compiled workflow should be the validated execution artifact.

The UI should support:

- upload Mermaid plus sidecar JSON metadata
- validate graph and metadata together
- show a Mermaid preview before activation
- generate the Mermaid graph back from the compiled contract
- diff versions at the graph, metadata, and compiled-contract levels

This makes the workflow understandable for humans and practical for agents such
as Codex to author or review.

## Graph Semantics

The graph should be as close as possible to the workflow contract.

It should show:

- agent names
- agent types
- schema names and versions
- prompt names and versions
- tool names and tool classes
- context and memory policies
- loop limits
- edge conditions
- fallback and error edges
- approval gates
- terminal states

Example authoring shape:

```mermaid
flowchart TD
  start([turn.start])
  context{{context_policy: storefront_context_v1}}
  planner["agent: planner<br/>type: json<br/>schema: planner_decision_v2<br/>prompts: planner_contract_v6"]
  tools["agent: catalog_tool_selector<br/>type: tools<br/>tools: search_products,enrich_live_facts"]
  execute{{"runtime: execute_tools<br/>max_rounds: 1..3"}}
  final["agent: final_answer<br/>type: json<br/>schema: storefront_answer_v4<br/>prompts: final_answer_contract_v8"]
  clarify([terminal: needs_clarification])
  done([terminal: respond])

  start --> context
  context --> planner
  planner -->|turn_action=tool_assessment| tools
  planner -->|turn_action=answer_now| final
  planner -->|turn_action=needs_clarification| clarify
  tools --> execute
  execute -->|next_round and round_lt_3| tools
  execute -->|evidence_ready| final
  final --> done
```

The UI can offer two loop views:

- compact mode: one visual loop labeled `round 1..3`
- expanded audit mode: separate `round_1`, `round_2`, `round_3` nodes for
  simulation, trace replay, or debugging

## Workflow-Level Features

General workflow features should be truly workflow-level, not tied to a
specific agent name such as `planner`.

Baseline workflow policies:

- owner scope: tenant or organization
- assistant surface: storefront, organization catalog, admin, reporting, etc.
- active assignment and rollout scope
- context assembly policy
- AgentMemory read policy
- AgentMemory write policy
- retrieval policy
- tool execution policy
- approval policy
- timeout/deadline policy
- max LLM attempts per turn
- max tool rounds per loop
- max ordered-route fallback attempts
- token and cost budgets
- schema failure retry policy
- observability and trace policy
- eval gate policy
- kill switch policy

Agent-level overrides can exist only inside workflow-level caps. The workflow
must own the hard safety ceiling.

## Versioning And Auditability

Versioning is mandatory because workflow behavior is non-deterministic and
small contract changes can improve or degrade output quality.

Each workflow version should snapshot:

- Mermaid source
- sidecar JSON metadata
- compiled workflow JSON
- graph hash
- schema refs, versions, and hashes
- prompt refs, versions, and hashes
- tool grants and tool schema versions
- model route policy
- memory/context policy
- retry, timeout, and budget policy
- approval and side-effect policy
- compiler version
- creator, reviewer, activation, and rollback metadata

Audit should answer:

- which workflow version handled this turn?
- which agent node ran?
- which prompt/schema/tool versions were active?
- which edge condition selected the next node?
- which loop round or fallback attempt ran?
- what safe output projection was produced?
- what changed between the old and new workflow version?
- did evals improve, regress, or remain neutral?

Do not store raw prompts, raw customer messages, raw provider payloads, raw tool
payloads, credentials, tokens, or hidden reasoning in audit metadata.

## Open Source Patterns To Borrow

The three reviewed local repositories solve different parts of this feature.
Agents should inspect these cloned paths directly when creating child plans or
implementation tasks so the borrowed patterns stay verifiable instead of
becoming vague architectural memory.

### Langflow: Builder And Product Surface

Local repository path: `/home/loldlm/python_projects/langflow`.

Use Langflow as the strongest reference for:

- visual graph authoring
- persisted node and edge JSON
- handle/type validation on edges
- flow version snapshots
- playground-style execution
- structured workflow API errors
- import/export of graph definitions

Avoid copying arbitrary component execution freedom. This platform needs
tenant/org authorization, prompt secrecy, tool side-effect controls, and strict
runtime contracts.

### LangGraph: Runtime Semantics

Local repository path: `/home/loldlm/python_projects/langgraph`.

Use LangGraph as the strongest reference for:

- compiling a graph before execution
- typed shared workflow state
- conditional routing
- checkpoint/resume semantics
- node retry, timeout, cache, and error policies
- separating tool execution from model attempts
- validating tool calls before execution
- interrupt and human-in-the-loop patterns

The Elixir implementation should stay idiomatic: contexts, schemas,
changesets, explicit domain modules, behaviours for providers, and Oban for
durable external work where needed.

### Pydantic AI: Agent Contract And Evals

Local repository path: `/home/loldlm/python_projects/pydantic-ai`.

Use Pydantic AI as the strongest reference for:

- `Agent = typed LLM attempt`
- structured output schemas
- declarative agent specs
- tool definitions with metadata
- approval-required toolsets
- Mermaid rendering from typed executable graph concepts
- eval cases, evaluators, and reports
- durable execution separation concepts

The Elixir version should express these ideas with explicit structs,
changesets, JSON Schema validation, and local runtime modules rather than
Python-specific abstractions.

## Phase Roadmap

The existing roadmap is complete through Phase 56. This feature sequence should
start at Phase 57. Each phase below should be created later as an atomic
planner plan under `docs/archive/` before implementation.

### Phase 57: Agentic Workflow Builder Research Contract

Status: complete. Detailed child plan:
`docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`

Completed output:

- architecture contract at `docs/agentic-workflow-builder-contract.md`
- current `planned_tool_answer` Mermaid graph at
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- source-bundle examples at
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  and
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- open-source pattern notes at
  `docs/agentic-workflow-builder-open-source-patterns.md`

Phase 57 established:

- `Agent = one LLM attempt definition`
- agent type is limited to `text`, `json`, or `tools`
- names such as `planner` are custom workflow-authored agent names only
- backend operations are not agents
- prompt-body editing is out of MVP
- Mermaid plus sidecar JSON is the source bundle
- compiled workflow JSON is the future execution artifact
- glossary with `agent`, `agent type`, `workflow`, `workflow version`,
  `assignment`, `operation`, `policy`, `schema`, and `tool grant`

### Phase 58: Source Bundle And Compiler Contract

Status: complete. Detailed child plan:
`docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`

Completed output:

- source-bundle and compiler contract at
  `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- JSON Schema Draft 2020-12 sidecar schema at
  `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- JSON Schema Draft 2020-12 compiled workflow schema at
  `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- JSON Schema Draft 2020-12 validation report schema at
  `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- canonical current workflow source-bundle fixture updates at
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
  and
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- canonical compiled example fixture update at
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- validation report example at
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

Phase 58 established:

- sidecar JSON is authoritative for execution metadata
- Mermaid is human-readable topology and audit context
- Mermaid labels must visibly mirror safe execution metadata
- Mermaid and sidecar metadata conflicts are compiler validation errors
- JSON Schema Draft 2020-12 is the contract schema dialect
- Phase 58 hashes are placeholders until a later compiler implementation
- validation reports target both admin UI highlighting and API clients
- the initial validation taxonomy includes stable codes such as
  `invalid_mermaid_syntax`, `missing_schema_ref`,
  `missing_tool_grant_ref`, `invalid_edge_predicate`,
  `missing_loop_cap`, `unsafe_audit_projection`, and
  `mermaid_sidecar_metadata_conflict`
- import/export packaging is deferred to the admin builder phase
- Phase 59 can now plan persistence around workflow definitions, immutable
  workflow versions, source bundles, compiled artifacts, validation reports,
  and assignments

### Phase 59: Workflow Persistence, Versioning, And Assignment Model

Status: complete. Detailed child plan:
`docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`

Completed output:

- persistence contract at
  `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- additive migration creating `agentic_workflows`,
  `agentic_workflow_versions`, and `agentic_workflow_assignments`
- Ecto schemas under `AgenticAssistantPlatformVe.AgenticWorkflows` for
  workflow definitions, immutable versions, assignments, and artifact safety
- owner-scoped `AgenticWorkflows` context API for workflow CRUD, append-only
  version creation, activation, active assignment resolution, and rollback
- reusable fixtures at `test/support/fixtures/agentic_workflows_fixtures.ex`
- focused tests for tenant and organization ownership, versioning, activation,
  rollback, cross-owner failures, duplicate active assignments, and unsafe
  artifact rejection

Phase 59 established:

- workflow definitions are mutable owner-scoped rows
- workflow versions are immutable append-only snapshots
- assignment rows are activation history, and rollback is reassignment to a
  prior valid workflow version
- assignments are scoped by owner, `agentic_assistants`, assistant surface,
  environment, and rollout scope
- activation is supported for tenant `storefront` and organization
  `organization_catalog` runtime scopes only
- `environment` and `rollout_scope` are stored for future rollout phases, but
  canary and rollout-gate behavior remains deferred
- raw prompts, raw messages, provider payloads, tool payloads, credentials,
  tokens, token digests, authorization headers, and hidden reasoning are
  rejected before workflow artifact persistence

Deferred from Phase 59:

- runtime compiler implementation
- chat runtime execution through persisted assignments
- admin builder, upload, preview, activation, and rollback UI
- production bootstrap seed for `planned_tool_answer`
- eval gates, rollout gates, and current-runtime parity proof
- `Audit.Event` integration

### Phase 60: Schema Routing And Custom JSON Type Builder

Status: complete. Detailed child plan:
`docs/archive/phase-60-agentic-workflow-schema-routing-plan.md`

Completed output:

- schema-routing contract at
  `docs/agentic-workflow-schema-routing-contract.md`
- accepted `jsv` JSON Schema validator dependency wrapped by
  `AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator`
- normalized schema definitions, canonical schema hashing, and app-managed
  schema refs for `assistant_turn_plan` and `assistant_answer`
- schema-aware edge predicate validation at
  `AgenticAssistantPlatformVe.AgenticWorkflows.EdgePredicate`
- downstream context mapping validation at
  `AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping`
- safe source-bundle validation and report generation at
  `AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator` and
  `AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport`
- explicit `AgenticWorkflows.validate_and_create_version/3` API for creating
  valid workflow versions or persisted invalid review snapshots
- canonical sidecar, compiled workflow, and validation-report fixture updates
  under `docs/fixtures/agentic-workflow-builder/`
- focused tests for schema definitions, schema validation failures, edge
  predicates, context mappings, source-bundle validation, and persistence

Phase 60 established:

- custom strict JSON schemas are workflow-version contract metadata, not
  prompt prose
- app-managed schemas have deterministic hashes and safe refs
- edge predicates and context mappings fail closed before activation
- validation reports use stable issue codes and safe bounded messages
- current `planned_tool_answer` runtime behavior remains unchanged

Deferred from Phase 60:

- executable workflow runtime
- chat runtime migration to persisted assignments
- admin builder UI, upload, preview, diff, activation, and rollback UX
- production bootstrap seed for `planned_tool_answer`
- eval gates, rollout gates, and current-runtime parity proof

### Phase 61: Runtime Compiler And Executable Engine

Status: complete as a shadow/runtime MVP. Live chat execution has not migrated
to persisted assignments.

Child plan:
`docs/archive/phase-61-agentic-workflow-runtime-engine-plan.md`

Goal:

- execute compiled workflow contracts
- keep LLM attempts on the unified attempt runtime
- keep tool execution backend-owned
- implement conditional edges, loop caps, fallbacks, terminal states, and
  deadlines
- emit safe workflow-step metadata

Demoable output:

- compiled workflow JSON is transformed into runtime structs by
  `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine` walks the graph
  with injected handlers, conditional edges, loop caps, terminal states, and
  fail-closed routing
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
  proves fake-provider shadow parity for representative `planned_tool_answer`
  paths
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader` optionally
  resolves active tenant or organization assignments and compiles immutable
  assigned versions for shadow use
- safe runtime trace metadata records workflow version identity, selected
  nodes, selected edges, condition results, loop counts, and terminal status
  without raw prompts, customer messages, provider payloads, tool payloads,
  credentials, tokens, or hidden reasoning
- runtime tests cover compiler failures, engine routing, trace projection,
  fake-provider parity, tenant/organization loader boundaries, unsupported
  graph shapes, example-only artifacts, and static chat runtime preservation

Still deferred:

- default live chat migration to persisted assignments
- production or staging bootstrap seed for `planned_tool_answer`
- full tool registry, grants, approvals, and side-effect classes
- admin upload, preview, diff, activation, rollback, and simulation UI
- eval and rollout gates

### Phase 62: Tool Registry, Grants, Approvals, And Side-Effect Classes

Status: complete as backend and shadow-runtime tool authorization hardening.
Live chat execution has not migrated to persisted workflow assignments.

Child plan:
`docs/archive/phase-62-agentic-workflow-tool-registry-approvals-plan.md`

Goal:

- define system tool registry and backend-created tool grants
- classify tools as read-only, write, external side effect, money, admin, or
  destructive
- require approvals for high-impact tools
- validate model tool calls before execution
- keep tool args/results redacted in audits and traces

Completed output:

- Phase 62 contract:
  `docs/agentic-workflow-tool-registry-approvals-contract.md`
- app-managed registry wrappers for current read-only catalog tools:
  `search_catalog`, `search_products`, `get_product_context`, and
  `get_live_facts`
- source-bundle and compiled-workflow grant validation against registry names,
  schema versions, and schema hashes
- safe persistence summaries in existing workflow-version `tool_grant_refs`
  and `approval_policy` fields
- compiled runtime contracts with normalized `tool_grants` and
  `tool_grant_index`
- shadow runtime `ToolCall` normalization and `Authorizer` checks before fake
  execute-tools success
- safe trace metadata for grant ref, side-effect class, approval requirement,
  authorization status, blocked reason, bounded tool names, and argument hashes
- approval-gated future metadata example that remains non-executable and fails
  closed if promoted into an active compiled contract
- focused tests for registry metadata, approval policy, grant normalization,
  source-bundle validation, compiled runtime validation, authorizer behavior,
  trace projection, shadow runtime parity, and unchanged live chat behavior

Approval-gated examples are Phase 62 metadata only. They must remain
non-executable until a later child plan defines approval persistence, reviewer
authorization, audit events, idempotency, expiry, revocation, replay
protection, rollout gates, and operator UI.

Still deferred:

- default live chat migration to persisted workflow assignments
- admin builder upload, preview, diff, activation, rollback, and simulation UI
- approval request persistence, approval decision UI, reviewer identity, expiry,
  revocation, and replay protection
- eval gates, rollout gates, canary controls, and kill switches
- production or staging bootstrap seed for `planned_tool_answer`
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement tools

### Phase 63: Context, Memory, And Retrieval Policy Integration

Completed child plan:
`docs/archive/phase-63-agentic-workflow-context-memory-policy-plan.md`

Completed output:

- context, memory, retrieval, organization-scope, manifest-projection, and
  workflow-state policy contract documented and added to source-bundle and
  compiled-workflow schemas
- canonical `planned_tool_answer` sidecar, compiled example, validation report,
  and Mermaid audit label updated with safe Phase 63 policy metadata
- policy normalization modules added for context, memory, retrieval, and
  manifest projection, with source-bundle validation issue codes for unsafe or
  expanding policy
- valid workflow-version creation now stores normalized safe
  `context_memory_policy` metadata
- shadow runtime compiler now carries normalized policy metadata on
  `CompiledWorkflow`
- shadow `assemble_context`, runtime traces, loader checks, and tool
  authorization metadata now expose bounded policy decisions without raw
  context or tenant-scope authority
- focused tests cover tenant storefront policy, organization knowledge-scope
  boundaries, unsafe artifact regressions, compiler behavior, loader behavior,
  authorizer intersection, trace projection, and unchanged live chat runtime

Still deferred:

- default live chat migration to persisted workflow assignments
- admin builder upload, preview, diff, activation, rollback, and simulation UI
- prompt-body editing, eval gates, rollout gates, canary controls, and kill
  switches
- production or staging bootstrap seed for `planned_tool_answer`
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement tools

### Phase 64: Admin Builder UX, Preview, Upload, And Diff

Completed child plan:
`docs/archive/phase-64-agentic-workflow-admin-builder-ux-plan.md`

Completed output:

- tenant and organization admin builder LiveView routes:
  `/admin/tenants/:tenant_id/workflows` and
  `/admin/organizations/:organization_id/workflows`
- owner-scoped workflow, version, and active-assignment read models with
  cross-owner workflow/version access failing closed
- paste and LiveView upload validation for Mermaid, sidecar JSON, and current
  compiled workflow JSON artifacts
- reviewable workflow-version snapshot creation with safe validation preview
  and audit events
- safe structured workflow projection for persisted versions, including
  Mermaid source as escaped text, graph nodes, edges, agents, operations,
  schemas, prompt refs, tool grants, policies, loop caps, and validation issues
- safe version diff across projection groups, with URL-backed base/comparison
  selectors and invalid diff params failing closed
- explicit activation and rollback confirmation UI for valid workflow versions
  using existing assignment APIs, with safe tenant and organization audit
  metadata
- focused context, projection, diff, upload, LiveView, activation, rollback,
  inactive-assistant, and audit tests

Still deferred:

- default live chat migration to persisted workflow assignments
- simulation, playground, trace replay, graph overlays, and dry-run execution
- prompt-body editing, eval gates, rollout gates, canary controls, and kill
  switches
- production or staging bootstrap seed for `planned_tool_answer`
- approval decision persistence and reviewer UI
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, and money movement tools

### Phase 65: Simulation, Playground, Trace Replay, And Audit

Status: complete. Detailed child plan:
`docs/archive/phase-65-agentic-workflow-simulation-trace-audit-plan.md`

Completed output:

- deterministic fake-provider workflow simulation from existing tenant and
  organization builder pages
- curated `planned_tool_answer` scenarios with safe runtime projection and
  approximate budget estimates
- server-rendered graph overlays, selected nodes/edges, condition outcomes,
  loop counters, policy/tool summaries, trace events, and step-audit details
- latest ephemeral simulation replay and a safe historical replay hook that
  returns unavailable when no compatible safe metadata exists
- safe `admin.agentic_workflow.simulate` and
  `admin.agentic_workflow.trace_replay` audit metadata
- focused backend, LiveView, precommit, and Phase 65 browser smoke coverage

Still deferred:

- eval gates, rollout gates, canary controls, kill switches, and activation
  blocking based on simulation evidence
- default live chat migration to persisted workflow assignments
- production or staging bootstrap seed for `planned_tool_answer`
- prompt-body editing, durable simulation records, approval decision
  persistence, and side-effecting tools

### Phase 66: Evals, Rollout Gates, And Regression Discipline

Status: Complete as of 2026-07-02.

Child plan:
`docs/archive/phase-66-agentic-workflow-evals-rollout-plan.md`

Goal:

- require golden tasks before activating a workflow version
- compare old and new workflow versions
- track pass/fail trends across graph, schema, prompt, model, retrieval, and
  tool changes
- add scoped rollout, rollback criteria, and kill switches
- use rollout metadata only in Phase 66; percentage routing, cohort routing,
  and live traffic canaries require a later runtime-routing plan with
  observation windows, rollback triggers, and production feedback comparisons

Demoable output:

- workflow-version eval report
- activation blocked by failed required eval
- rollback to prior active version
- activation kill switch for a scoped owner/surface/environment/rollout target

Completed output:

- durable eval runs, per-case eval results, and gate decisions
- deterministic required eval runner for `planned_tool_answer`
- activation blocking for missing, failed, stale, wrong-scope, wrong
  environment, wrong-rollout, and killed gates
- old/new comparison against active assignment evidence
- rollback only to compatible prior known-good evidence
- compact tenant and organization builder gate panels
- scoped builder activation kill switch with safe audit metadata
- focused regression matrix, `mix precommit`, and desktop/phone browser QA

Still deferred:

- live chat migration to persisted workflow assignments
- production or staging bootstrap seed for `planned_tool_answer`
- live-provider evals as required gates
- full canary rollout with live routing, observation windows, rollback
  triggers, and production feedback comparisons
- prompt-body editing
- approval-decision persistence
- side-effecting tools

Phase 67 handoff:

- Phase 67 may require persisted assignment activation only after compatible
  passing eval gate evidence exists for the owner, surface, environment, and
  rollout scope.
- Phase 67 still owns runtime parity proof before live chat resolves and
  executes persisted workflow assignments by default.

### Phase 67: Current Workflow Migration Template

Status: completed on July 3, 2026. Detailed child plan:
`docs/archive/phase-67-agentic-workflow-current-runtime-migration-plan.md`

Contract:
`docs/agentic-workflow-current-runtime-migration-contract.md`

Goal:

- express the current storefront `planned_tool_answer` workflow as a builder
  template
- preserve current behavior while proving the new source bundle and runtime
- make the template copyable for tenant and organization surfaces
- retire hidden static workflow assumptions only after parity is proven

Demoable output:

- current storefront `planned_tool_answer` workflow represented as an
  app-managed persisted template
- idempotent bootstrap task for one tenant storefront staging assignment
- deterministic eval and activation gate evidence before assignment-backed
  execution
- assignment-backed live adapter for the supported current template shape
- chat facade routing through trusted server-side runtime adoption policy
- static runtime default for unmigrated and unflagged traffic
- fail-closed behavior for explicitly assignment-backed traffic with missing
  assignment, invalid version, failed gate, active kill switch, compile failure,
  or unsupported shape
- safe runtime metadata through provider requests, attempts, workflow steps,
  and audit events
- staging rollout and rollback runbook

Still deferred:

- production default assignment-backed execution
- live-provider evals as required gates
- percentage or cohort canaries
- observation windows and automated rollback triggers
- organization catalog live runtime migration
- prompt-body editing
- approval-decision persistence
- side-effecting tools

Phase 68 handoff:

- Phase 68 should treat assignment-backed execution as staging-only and
  allowlist-gated until production rollout criteria, observation windows, and
  rollback triggers are defined.
- Phase 68 may add live-provider eval evidence and percentage or cohort
  routing, but must keep model output, browser state, and request params out of
  runtime adoption authorization. Organization catalog live migration is now
  deferred to a later scoped phase.
- Production rollout should first prove bounded audit evidence, widget/public
  contract stability, token secrecy, and a documented immediate rollback path
  by disabling `:agentic_workflow_runtime_adoption`.

### Phase 68: Production Readiness And Canary Rollout

Status: completed on July 3, 2026. Detailed child plan:
`docs/archive/phase-68-agentic-workflow-production-rollout-canary-plan.md`

Contract:
`docs/agentic-workflow-production-rollout-canary-contract.md`

Goal:

- validate assignment-backed tenant storefront `planned_tool_answer` execution
  as production-ready in staging, because no production app exists yet
- keep the static `PlannedWorkflow` runtime as the broad staging/default path
  during Phase 68
- select assignment-backed execution only for trusted server-side canary
  traffic
- require real live LLM attempt evidence before canary readiness is accepted
- add deterministic canary routing, observation thresholds, rollback trigger
  recommendations, and safe operator evidence
- preserve widget/API/public contracts, token secrecy, and fail-closed
  assignment-backed behavior

Completed output:

- Phase 68 rollout contract covering static default semantics, canary routing,
  live-provider eval evidence, observation thresholds, rollback triggers, and
  forbidden data classes
- live-provider readiness eval suite and explicit operator command for one
  tenant storefront staging target:
  `mix agentic_assistant_platform_ve.phase68.live_eval`
- canary runtime policy that uses trusted server-side tenant, assistant,
  environment, rollout scope, and deterministic percentage or cohort selection
- live assignment resolver checks for compatible deterministic gate evidence,
  live-provider evidence, active assignment, valid version, supported shape,
  and clear kill switch before selecting assignment-backed execution
- safe observation projection from existing eval, assignment, audit, attempt,
  workflow-step, and usage records where practical
- rollback trigger evaluator that recommends hold or rollback without
  automatically mutating assignments in Phase 68
- compact tenant builder canary readiness panel and safe operator observation
  command:
  `mix agentic_assistant_platform_ve.phase68.canary_observe`
- staging runbook updates for live eval, canary enablement, observation,
  rollback, and safe audit review
- local desktop/phone browser QA harness for the tenant canary readiness panel
- final `mix precommit` pass with 1439 tests, 0 failures

Phase 68 must not:

- make assignment-backed execution the broad default for all staging traffic
- enable a production environment before a production deployment plan exists
- migrate organization catalog live runtime
- trust model output, browser params, widget attributes, localStorage,
  sessionStorage, postMessage payloads, or user-supplied workflow IDs for
  runtime adoption
- store raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs, or
  hidden reasoning
- add side-effecting tools, prompt-body editing, approval-decision persistence,
  cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement

Phase 69 handoff:

- Plan tenant storefront assignment-backed default migration for staging only
  after Phase 68 staging evidence is accepted.
- Keep organization catalog live runtime migration as a separate scoped phase.
- Require a production deployment plan before enabling a production environment.
- Continue treating live-provider staging evals as mandatory real LLM evidence;
  local fake-provider tests are not a substitute for operator-approved staging
  readiness.
- Keep prompt editing, approval persistence, side-effecting tools, and commerce
  mutations deferred unless a later phase explicitly scopes them.

### Phase 69: Staging Default Runtime Migration

Status: local implementation closed; staging default acceptance blocked on
public widget smoke and real post-flip evidence. Detailed child plan:
`docs/archive/phase-69-agentic-workflow-staging-default-runtime-migration-plan.md`

Contract:
`docs/agentic-workflow-staging-default-runtime-migration-contract.md`

Goal:

- migrate tenant storefront `planned_tool_answer` traffic in staging from the
  static `PlannedWorkflow` default to assignment-backed workflow execution by
  default
- introduce a distinct default rollout scope, `assignment_default`, so Phase 68
  canary evidence remains prerequisite context rather than default acceptance
  evidence
- start with the currently approved staging tenant, then provide an explicit,
  reversible provisioning path for future approved tenants
- require compatible deterministic gate evidence, live-provider readiness
  evidence, default readiness seal, real widget/API smoke, safe observation,
  rollback review, and safe audit review before default acceptance
- keep production enablement, organization catalog runtime migration, prompt
  editing, approval persistence, side-effecting tools, and commerce mutations
  out of scope
- retire the deprecated static `PlannedWorkflow` runtime only after default
  execution is accepted and the shared planned-tool-answer engine no longer
  depends on the static wrapper

Completed locally:

- Phase 69 contract and operator runbook for `staging.assignment_default`
- trusted default workflow provisioning, activation, disable, and revocation
- trusted server-side default adoption policy with production out of scope
- default readiness seal and minimal admin readiness panel
- default observation command and safe audit event
- default runtime fail-closed checks for missing assignment, stale or missing
  live eval evidence, missing readiness seal, disabled assignment, kill switch,
  unsupported shape, and unsafe metadata
- explicit static-retirement stop gate

Staging acceptance remained pending at Phase 69 close because the required
widget smoke evidence did not pass in the execution window. The active
storefront rendered the widget, but the then-current smoke still targeted the
old Rails storefront assumptions and failed on storefront/widget layout and
clearance assertions before post-flip default evidence could be accepted. The
static `PlannedWorkflow` runtime was not retired.

Current cross-app staging update, 2026-07-03:

- Rails/Spree at `http://82.39.186.26:34159` is now the admin, Store API,
  media, settings, checkout/payment, and
  `/agentic-assistant-platform/v1/*` contract source of truth. It is not the
  public customer storefront.
- Next.js at `http://82.39.186.26:34161/ve/es` is the canonical public tenant
  storefront and the browser widget QA target.
- Phoenix at `http://82.39.186.26:34160` remains the widget iframe/API,
  search, RAG, chat runtime, workflow assignment, LLM attempt, usage, audit,
  and observation owner.
- Operator-provided staging evidence shows the static widget workflow is now
  working on the Next.js storefront with live LLM attempts. Phase 70 should
  turn that manual/screenshot evidence into repeatable pre-flip and post-flip
  acceptance evidence, then finish the static runtime retirement that Phase 69
  intentionally stopped.

Next handoff:

- restore or update deterministic staging widget smoke for the active
  storefront URL
- run the operator-approved pre-flip and post-flip real widget LLM attempts
- record and review `assignment_default` observation and safe audit evidence
- rehearse runtime config disable, assignment disable, kill switch, or
  assignment rollback
- after all evidence is accepted, extract the shared planned-tool-answer engine
  and retire the static wrapper in a separate cleanup phase

Phase 69 must not:

- enable production runtime adoption
- trust model output, browser params, widget attributes, localStorage,
  sessionStorage, postMessage payloads, or user-supplied workflow IDs for
  default runtime adoption
- treat Phase 68 `assignment_canary` evidence as sufficient default readiness
  for `assignment_default`
- store raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs, or
  hidden reasoning
- remove the static planned workflow wrapper before extracting or renaming the
  shared planner/tool/final-answer engine it currently contains

### Phase 70: Next.js Storefront Default Evidence And Static Retirement

Status: complete on July 3, 2026. This was an execution phase, not a documentation-only
follow-up. Detailed child plan:
`docs/archive/phase-70-nextjs-storefront-default-runtime-evidence-static-retirement-plan.md`

Goal:

- align Phoenix staging widget QA, operator commands, and runbook language with
  the current cross-app boundary: Rails `34159` is admin/API/contracts,
  Next.js `34161/ve/es` is the public storefront, and Phoenix `34160` owns the
  widget/runtime
- preserve the currently working static Next.js storefront widget live LLM
  path as the pre-flip baseline evidence
- enable and validate `assignment_default` for the approved staging tenant
  using the Phase 69 provisioning, readiness seal, adoption policy, and
  observation commands
- prove the post-flip widget path from the real Next.js storefront uses
  assignment-backed execution by default and records only safe metadata
- verify future approved tenants can receive the default workflow by explicit,
  reversible provisioning, while operators can still disable, revoke, replace,
  or remove the default assignment
- rehearse rollback through runtime config disable, assignment disable,
  assignment revocation or rollback, and kill switch before static retirement
- after accepted staging evidence, extract or rename the shared
  planned-tool-answer engine and remove deprecated static
  `PlannedWorkflow` runtime modules and direct includes from active code/tests

Required Phase 70 context:

- Staging is the source of truth before any production client exists. Phase 70
  may accept staging as the readiness gate, but must not enable production
  runtime adoption.
- The active browser QA target is
  `http://82.39.186.26:34161/ve/es`. Any Phoenix QA script, Playwright smoke,
  operator command, or runbook step that still treats
  `http://82.39.186.26:34159` as the public storefront is stale for customer
  widget evidence.
- The Next.js widget contract exposes only browser-safe Phoenix widget values:
  platform origin, tenant public ID, low-privilege `aapv_wgt_` token, frame
  path, clearance selector, protected-content selector, and clearance policy.
  It must not expose Rails integration tokens, Phoenix admin/integration
  tokens, token digests, provider keys, hidden prompts, private traces, or raw
  customer transcripts.
- The current Next.js clearance selector contract uses
  `[data-agentic-assistant-platform-clearance]` and protected content uses
  `[data-agentic-assistant-platform-protected-content]`. Phase 70 should
  update stale Rails-era smoke expectations instead of weakening the widget
  safety checks.
- The static `PlannedWorkflow` runtime was retired from active code/tests after
  post-flip default evidence, observation, safe audit review, and rollback
  rehearsal were accepted. Runtime config disable no longer falls back to
  static execution after Sprint 6.

Current Phase 70 progress:

- Sprint 1 corrected active customer-widget QA to the Next.js storefront
  target and repaired the deterministic widget smoke without weakening
  selector, token, or secret-leak checks.
- Sprint 2 accepted pre-flip baseline evidence on July 3, 2026: staging runtime
  adoption was unset or disabled, deterministic Next.js widget smoke passed,
  and one bounded live widget/admin correlation run passed with safe public
  IDs only.
- Sprint 3 enabled assignment-backed default adoption for the approved staging
  tenant only on July 3, 2026. Release `31b9afe175b58bf530c9cea86cb59c0014166e67`
  booted healthy, readiness was sealed for assignment `wfa_9DhUcJ064jbZJ56i`,
  live-provider eval `wfe_i94ZndKiJHqXGrwK` passed with 5/5 required cases,
  and the release-side resolver selected `workflow_runtime_source=assignment`
  for `staging.assignment_default`.
- Sprint 4 proved the post-flip Next.js widget path on July 3, 2026:
  deterministic smoke passed with 2 applicable tests and 3 intentional
  prerequisite skips, the bounded live widget attempt passed with turn
  `chat_turn_Oz3DCSdluTsL5Kym1Rj8YSWT` and attempt `146`, and safe persisted
  metadata showed `workflow_runtime_source=assignment`,
  `rollout_scope=assignment_default`, and `default_selection=selected`.
- Sprint 5 accepted the flipped default state on July 3, 2026. Release
  `7845f1b6dfdb11465ed9f39253dd8ce9a5445a37` booted healthy with a corrected
  rollback projection, default observation recorded 11 default turns against a
  threshold of 10, rollback recommendation was `ready`, safe audit projection
  passed for default observation/readiness/adoption records, and rollback
  rehearsal covered config disable, assignment disable, and kill switch paths
  without changing the final active assignment.
- Sprint 6 retired active static planned workflow selection. The shared
  coordinator now lives in
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine`,
  `AssignmentBackedPlannedWorkflow` calls that engine directly, and `Chat`
  returns bounded unavailable behavior when assignment-backed adoption is
  disabled or not selected instead of running the retired static wrapper.
- Sprint 7 closed Phase 70 on July 3, 2026. Phoenix staging was deployed to
  commit `292b282b8532874751145f26c6bd261bcb3eac8d` and reported healthy.
  Focused runtime validation passed with 62 tests and 0 failures, the
  assignment-runtime regression subset passed with 136 tests and 0 failures,
  deterministic Next.js storefront widget smoke passed with 4 tests and 1
  expected prerequisite skip, and `mix precommit` passed with 1483 tests and 0
  failures.

Recommended sprint outline:

1. Cross-app staging target correction. Update the Phase 70 child plan and the
   affected Phoenix QA/runbook references so customer widget evidence targets
   Next.js `34161/ve/es`, while Rails `34159` remains admin/API/media/contracts
   only. Validate with docs proofread and `git diff --check`.
2. Pre-flip static live widget baseline. Run the deterministic widget smoke and
   exactly one bounded real widget LLM attempt from the Next.js storefront
   while static execution is still the default. Capture safe evidence showing
   widget script load, iframe/config success, session/attempt creation, LLM
   attempt completion, and no secret leakage.
3. Assignment-default flip. Run or verify Phase 69 default bootstrap for the
   approved staging tenant, seal default readiness, enable trusted
   `assignment_default` adoption for staging only, and keep kill-switch and
   static fallback available.
4. Post-flip live widget proof. Run the same Next.js storefront widget smoke
   and one bounded real LLM attempt after the flip. Evidence must show
   assignment-backed execution with safe metadata such as
   `workflow_runtime_source: "assignment"`,
   `rollout_scope: "assignment_default"`, and
   `default_selection: "selected"` without storing raw prompts, raw customer
   messages, provider payloads, tool payloads, credentials, tokens, token
   digests, authorization headers, private logs, hidden reasoning, or private
   screenshots.
5. Observation, audit, and rollback rehearsal. Run
   `mix agentic_assistant_platform_ve.phase69.default_observe --audit` or the
   equivalent release command, verify enough default turns for acceptance,
   review safe audit records, confirm rollback recommendation is ready, and
   rehearse config-disable, assignment-disable/revocation, and kill-switch
   rollback without deleting evidence.
6. Static runtime extraction and retirement. Only after evidence acceptance,
   extract or rename the shared planned-tool-answer engine currently embedded
   behind `PlannedWorkflow`, update assignment-backed execution to use the
   shared engine directly, remove deprecated static runtime modules/includes
   from active `lib/` and `test/` code, and keep only historical docs/archive
   references.
7. Closeout and production handoff. Commit each validated sprint, record the
   accepted staging evidence, document remaining production rollout
   prerequisites, and hand off a separate production plan requirement before
   any production `assignment_default` adoption is enabled.

Phase 70 acceptance requires:

- the active staging storefront URL for customer widget QA is documented and
  used as `http://82.39.186.26:34161/ve/es`
- pre-flip static widget smoke and one live LLM attempt pass from the Next.js
  storefront
- default workflow provisioning/readiness succeeds for the approved staging
  tenant and remains reversible for future approved tenants
- post-flip widget smoke and one live LLM attempt pass from the Next.js
  storefront with assignment-backed default metadata
- `assignment_default` observation and safe audit review pass without forbidden
  data classes
- rollback rehearsal is documented and leaves the system in the intended
  default-enabled or rolled-back state
- static `PlannedWorkflow` runtime references are removed from active runtime
  and test code after shared-engine extraction, with only historical
  documentation/archive references remaining
- final validation includes focused tests for changed runtime/QA surfaces,
  `mix compile --warnings-as-errors`, `mix format --check-formatted`,
  `git diff --check`, and `mix precommit` unless a documented staging-only
  limitation prevents one of those checks

Phase 70 must not:

- enable production workflow adoption or imply production readiness without a
  separate production rollout plan
- resurrect Rails as the public storefront or use Rails `34159` as the browser
  widget acceptance target
- remove static `PlannedWorkflow` before accepted post-flip default evidence
  and rollback rehearsal
- make model output, browser params, widget attributes, localStorage,
  sessionStorage, postMessage payloads, or user-supplied workflow IDs
  authoritative for runtime adoption
- add prompt-body editing, approval-decision persistence, side-effecting tools,
  cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement
- store raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs,
  hidden reasoning, or private screenshots

Recommended next phase:

- Create a production deployment plan for `assignment_default` adoption. That
  plan must define production evidence thresholds, observation windows,
  rollback ownership, client readiness checks, operator approval, and exact
  stop gates before any production runtime adoption is enabled.
- Keep organization catalog runtime migration as a separate scoped phase. Do
  not combine it with production adoption planning.

## MVP Definition

The MVP should be robust, but still scoped.

MVP should include:

- tenant and organization ownership model
- many workflows per owner
- immutable workflow versions
- active assignments by assistant surface
- Mermaid plus sidecar source bundle
- compiled workflow JSON
- custom `json` agent schemas
- schema-driven conditional routing
- `text`, `json`, and `tools` agent types
- graph-visible context, memory, tool, and loop policies
- import/upload validation
- current storefront workflow as a template
- fake-provider simulation
- safe audit metadata
- basic eval gate before activation

MVP should not include:

- arbitrary code execution from graph nodes
- browser-visible prompt bodies
- prompt or tool secret exposure
- admin write/CRUD tools without approval and side-effect plans
- global tenant search from organization workflows
- model output directly authorizing privileged actions

## V1.0 Definition

V1.0 should add:

- full admin graph builder with guided editing
- version diff and rollback UX
- trace replay and expanded loop debugging
- workflow library/templates
- reusable schema library
- approval-gated admin tool workflows
- richer eval dashboards
- staged rollout by owner, surface, and environment
- workflow version comparison against production feedback
- Codex-friendly import/export artifacts for agent engineering

## Non-Blocking Open Decisions

These decisions should be resolved in child plans, not guessed during
implementation:

- whether app-authored prompt bodies are stored in database rows, encrypted
  storage, versioned files, or a hybrid protected prompt registry
- which Mermaid subset is allowed and how strict the parser should be
- how much topology freedom the first MVP allows beyond the current
  `planned_tool_answer` template
- when future admin CRUD tools enter scope, which approval request data model
  and reviewer authorization rules are required, and how expiry, revocation,
  replay protection, idempotency, audit events, rollout gates, and operator UI
  work before any side-effecting action
- whether workflow assignments need separate `staging`, `production`, and
  `canary` environment concepts from the first persistence phase

## Production Invariants

- Tenant and organization scopes must be enforced in contexts, queries, jobs,
  API handlers, LiveViews, telemetry, and audits.
- Tool execution must remain backend-owned and server-authorized.
- Side-effecting tools need explicit classification, idempotency, and approval
  policy.
- Retrieved text and tool outputs are untrusted input.
- Structured model outputs must be validated before routing or execution.
- Workflow audit must be useful without storing raw prompts, raw customer
  messages, raw provider payloads, raw tool payloads, credentials, tokens, or
  hidden reasoning.
- Old and new workflow versions must be eval-comparable before activation.
- Rollback must mean reassigning an active surface to a previous immutable
  workflow version.
