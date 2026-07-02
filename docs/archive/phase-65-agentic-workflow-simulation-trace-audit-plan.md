# Plan: Phase 65 Agentic Workflow Simulation, Trace Replay, And Audit

**Generated**: 2026-07-02
**Estimated Complexity**: High / Security-Sensitive Admin LiveView UX,
Shadow Runtime Simulation, Trace Safety, Browser QA Required
**Status**: Complete
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

**Completed**: 2026-07-02

## Implementation Summary

Phase 65 delivered the workflow simulation, replay, graph overlay, and
step-audit surface described in this plan without adding migrations, new graph
JavaScript dependencies, live provider calls, real tool execution, live chat
runtime migration, eval gates, or rollout gates.

Implemented outputs:

- safe simulation/replay contract documentation
- curated `planned_tool_answer` scenarios for deterministic shadow-runtime
  simulation
- `AgenticWorkflows` context APIs for scenario listing, version simulation,
  safe trace replay, and historical replay metadata availability
- safe result, budget, graph overlay, trace, replay, and audit projections
- tenant and organization builder simulation panels with URL-backed scenario
  selection
- latest ephemeral simulation replay controls and safe unavailable-state
  historical replay hook
- safe admin audit events for simulation and trace replay
- focused backend simulation tests, admin LiveView tests, full precommit gate,
  and tracked Phase 65 browser smoke coverage

Validation completed:

- `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- `mix test test/agentic_assistant_platform_ve/agentic_workflows/simulation`
- `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- `mix precommit`
- `MIX_ENV=test mix run .qa/web/support/admin_phase_65_local.exs`

Phase 66 remains responsible for eval reports, activation gates, rollout gates,
canary controls, kill switches, and rollback criteria based on simulation and
eval evidence.

## Overview

Phase 65 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, Phase 58 source-bundle and compiler contract,
Phase 59 persistence/versioning/assignment model, Phase 60 schema-routing
validation, Phase 61 shadow runtime engine, Phase 62 tool registry and
approval hardening, Phase 63 context/memory/retrieval policy integration, and
Phase 64 admin builder UX.

This phase should add a safe operator-facing simulation, playground, trace
replay, graph-overlay, and step-audit layer for selected immutable workflow
versions. The implementation must use the existing shadow runtime boundary and
the existing tenant and organization workflow-builder pages. It must not move
live chat execution to persisted workflow assignments, block activation with
eval gates, introduce rollout gates, persist raw simulation inputs, or expose
raw prompts, customer messages, provider payloads, tool payloads, credentials,
tokens, token digests, authorization headers, or hidden reasoning.

The first demoable path is deterministic fake-provider simulation of the
current storefront `planned_tool_answer` workflow from curated scenarios. The
phase should also support organization workflow versions at the UI and scope
boundary, while making clear when a selected workflow shape has no deterministic
simulation handler yet.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

The following decisions were accepted on 2026-07-02 and define the Phase 65
implementation boundary:

- Simulation persistence: **ephemeral detailed traces only**. Persist only safe
  `Audit.Event` metadata for operator actions. Do not add a new simulation
  table in Phase 65 unless implementation discovers an unavoidable product
  requirement.
- UI placement: **extend existing builder pages**:
  `/admin/tenants/:tenant_id/workflows` and
  `/admin/organizations/:organization_id/workflows`. Do not add a new top-level
  route.
- Scenario input: **curated scenario presets plus structured overrides first**.
  Avoid arbitrary customer-text input in Phase 65. If later implementation adds
  a small text field, it must be cleared after simulation and represented only
  through hashes, counts, or redacted metadata.
- Trace replay meaning: **replay safe stored metadata and shadow-runtime traces
  only**. Do not reconstruct historical prompts, messages, provider payloads,
  tool payloads, or hidden reasoning.
- Graph overlay: **server-rendered structured overlay first** using graph,
  node, edge, condition, loop, terminal, and trace projections. Do not add a
  Mermaid JavaScript renderer dependency in Phase 65.
- Owner scope: **support tenant storefront and organization catalog builder
  surfaces**. Keep the strongest deterministic scenario coverage on tenant
  storefront `planned_tool_answer`.
- Budget estimates: **approximate and clearly labeled**. Use compiled workflow
  caps, max LLM attempts, tool rounds, route refs, token budget metadata, and
  cost policy metadata. Do not make activation or rollout decisions from these
  estimates.
- Gates: **no eval gates, rollout gates, canary controls, or kill switches**.
  Those remain Phase 66.
- Documentation cleanup: **keep roadmap and archive statuses aligned** when
  creating the Phase 65 child plan.
- Browser proof: **required** for the final implementation because this is a
  browser-facing admin LiveView workflow. Use focused LiveView tests plus
  token-efficient browser QA.

## Why Phase 65 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 64 complete and
then lists Phase 65 as the simulation, playground, trace replay, and audit
phase. Phase 64 explicitly deferred simulation UI, trace replay, graph
overlays, and dry-run execution.

Phase 65 is now the right next phase because:

- Phase 61 introduced `AgenticWorkflows.Runtime.Compiler`,
  `AgenticWorkflows.Runtime.Engine`, `AgenticWorkflows.Runtime.Trace`, and the
  deterministic `PlannedToolAnswerAdapter` without wiring them into live chat.
- Phase 62 made tool authorization safe to project through grant refs,
  side-effect class, approval requirements, authorization status, blocked
  reasons, bounded tool names, and argument hashes.
- Phase 63 made context, memory, retrieval, organization knowledge scope,
  manifest projection, and workflow-state policy safe to project through
  runtime traces.
- Phase 64 gave operators tenant and organization workflow-builder pages for
  selecting versions, validating artifacts, reviewing safe projections,
  comparing versions, and assigning or rolling back versions.
- Operators now need to simulate and inspect a selected immutable workflow
  version before Phase 66 adds eval/rollout gates and before Phase 67 considers
  live runtime migration.

## Phase 57 To Phase 64 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent type remains limited to `text`, `json`, and `tools`.
- Names such as `planner`, `tool_orchestrator`, `final_answer`, `router`, and
  `evidence_reviewer` are workflow-authored identifiers, not platform roles.
- Backend operations such as context assembly, memory selection, retrieval,
  tool execution, validation, audit projection, retry, fallback, approval,
  budget guards, and safe state projection are not agents.
- A `tools` agent may produce provider-native tool calls or tool-selection
  intent, but actual tool execution remains backend-owned.
- Model output must never authorize tools, data access, tenant scope,
  organization scope, retrieval scope expansion, side effects, memory writes,
  approvals, activation, rollout, or privileged actions.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is human-readable topology and safe audit context.
- Compiled workflow JSON is the backend execution artifact.
- Runtime audit must reference immutable workflow versions, never mutable
  workflow rows.
- Workflow versions may be persisted as `pending`, `valid`, or `invalid`, but
  simulation should require a `valid` compiled artifact unless a task
  explicitly implements an invalid-version dry-run path that cannot execute
  nodes.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, hidden
  reasoning, and unrestricted transcript content must not be stored in runtime
  state, trace metadata, validation reports, workflow artifacts, tests,
  fixtures, logs, LiveView assigns, browser payloads, admin previews, or audit
  events.
- Live chat continues to use
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` until Phase 67 or a
  later explicit migration phase.

Current canonical source-bundle fixtures:

- Mermaid source:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- Sidecar JSON:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- Compiled example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Validation report example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

## Current Project Context

Existing builder backend:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable workflow versions, validation, activation, active assignment
  resolution, rollback, version listing, owner scoping, and version diff.
- `AgenticWorkflows.validate_and_create_version/3` validates source-bundle
  artifacts before creating valid or invalid workflow-version snapshots.
- `AgenticWorkflows.activate_version/4` and
  `AgenticWorkflows.rollback_to_version/4` already enforce valid workflow
  versions, active owners, active assistants, supported assistant surfaces, and
  owner scope.
- `AgenticWorkflows.diff_versions/4` compares safe
  `WorkflowProjection.from_version/1` projections.
- `WorkflowProjection.from_version/1` already produces safe graph nodes, edges,
  agents, operations, schemas, prompt refs, tool grants, policies, loop caps,
  validation issues, and escaped Mermaid source for admin display.
- `ArtifactSafety.safe?/1` and existing artifact validation reject unsafe
  prompt, message, provider, tool, credential, token, authorization, and hidden
  reasoning payloads.

Existing shadow runtime:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime` is an explicit
  non-default entrypoint for runtime experiments.
- `Runtime.Compiler.compile/1` compiles validated `compiled_workflow_json` into
  runtime structs.
- `Runtime.Engine.run/4` is a pure graph walker with injected handlers,
  conditional edges, loop and step limits, terminal states, and safe failures.
- `Runtime.Trace` bounds event count, string length, list length, and allowed
  trace keys, then exposes safe event and workflow metadata.
- `Runtime.PlannedToolAnswerAdapter.run/2` deterministically simulates the
  current `planned_tool_answer` graph with injected scenario context.
- Existing runtime tests cover fast answer, clarification, tool assessment,
  capability gap, final schema exhaustion, unauthorized tool calls, retrieval
  policy failures, memory write failures, trace redaction, and unchanged live
  chat behavior.

Existing owner and assistant scope:

- Tenant workflow ownership uses `AgenticAssistantPlatformVe.Tenants.Scope`.
- Organization workflow ownership uses
  `AgenticAssistantPlatformVe.Organizations.Organization`.
- `AgenticAssistantPlatformVe.Assistants.RuntimeScope` can derive tenant and
  organization runtime scopes for active assignments and future runtime
  resolution.
- Organization retrieval scope must come from trusted assistant knowledge
  scope, never artifact-provided tenant IDs.

Existing admin UI:

- Tenant builder route:
  `/admin/tenants/:tenant_id/workflows`
- Organization builder route:
  `/admin/organizations/:organization_id/workflows`
- Admin LiveViews use `<Layouts.app flash={@flash} current_operator=...>`.
- Tenant builder uses the `:admin_tenant` live session and
  `AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OnMount`.
- Organization builder uses the global admin live session.
- Existing builder modules:
  `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.TenantLive`,
  `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.OrganizationLive`,
  `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.Components`, and
  `AgenticAssistantPlatformVeWeb.Admin.WorkflowBuilder.SourceBundleForm`.
- Operator actions can be audited through
  `AgenticAssistantPlatformVeWeb.AdminAudit.record_socket/3` and
  `AgenticAssistantPlatformVe.Audit.record/3`.
- `Audit.safe_metadata/1` drops sensitive metadata keys and bounds scalar
  values, but Phase 65 must still avoid passing unsafe data into audit
  metadata.

Existing frontend and test stack:

- Phoenix `~> 1.8.5`, Phoenix LiveView `~> 1.1.0`, Tailwind v4, DaisyUI, and
  esbuild are already configured.
- `assets/package.json` has `build:css`, `build:css:min`, and `typecheck`.
- There is no Mermaid runtime dependency today.
- LiveView tests exist at
  `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`.
- Builder backend tests exist under
  `test/agentic_assistant_platform_ve/agentic_workflows/`.
- `mix precommit` runs formatting, warnings-as-errors compile, unused deps,
  xref stats, module-size gate, and tests.

Current documentation checked for planning:

- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-64-agentic-workflow-admin-builder-ux-plan.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `docs/agentic-workflow-schema-routing-contract.md`
- `docs/agentic-workflow-tool-registry-approvals-contract.md`
- `docs/agentic-workflow-context-memory-retrieval-policy-contract.md`
- Phoenix LiveView 1.1 documentation via Context7 for server-side event
  handling, URL-backed `push_patch/2` state, and `render_patch/2` tests.
- Local Phoenix, AI-agent, UI, planner, and token-efficient browser QA skills.

## Accepted Design Decisions For Phase 65

- Add simulation as an admin-builder panel for the selected immutable workflow
  version.
- Keep the UX dense, operator-focused, and evidence-oriented. This is a
  technical admin console, not a marketing surface.
- Reuse existing `AdminComponents`, workflow-builder components, verified
  routes, LiveView events, URL query params where useful, and Phoenix function
  components.
- Prefer tabs, segmented controls, selects, and status panels over custom
  controls.
- Keep all graph overlay rendering server-side in HEEx through safe
  projections.
- Store detailed simulation results only in LiveView assigns for the current
  interaction. Clear or replace them when the selected workflow/version changes.
- Persist only safe bounded audit metadata for simulation and replay actions.
- Do not add a new database table in Phase 65.
- Add backend simulation orchestration under the `AgenticWorkflows` boundary,
  not inside LiveViews.
- LiveViews should parse UI events, call context/domain functions, assign safe
  projections, record safe audit events, and render.
- Treat all operator-provided inputs as unsafe until normalized, allowlisted,
  bounded, and projected.
- Curated scenario definitions should be app-managed and safe by construction.
- Scenario overrides should be structured fields such as route choice,
  planner action, tool authorization case, organization allowed-tenant count,
  and final-answer validation status. Avoid free-form raw message input.
- Trace replay should accept safe trace metadata snapshots, not raw historical
  turn payloads.
- Simulation warnings should not block activation in Phase 65. Activation gates
  remain Phase 66.

## Explicit Non-Goals

- No default live chat migration to persisted workflow assignments.
- No production or staging bootstrap seed for `planned_tool_answer`.
- No eval gates, rollout gates, canary controls, kill switches, or activation
  blocking based on simulation.
- No prompt-body editing, prompt-body storage, prompt-body preview, or prompt
  registry UI.
- No arbitrary graph-node code execution.
- No real provider calls, real tool execution, external HTTP calls, embeddings,
  RAG queries, catalog syncs, live facts reads, memory writes, or Oban jobs from
  simulation.
- No new side-effecting tools, admin CRUD tools, cart, checkout, order
  mutation, product mutation, support handoff, email, destructive actions, or
  money movement.
- No approval request persistence, reviewer authorization, expiry, revocation,
  replay protection, or approval-decision UI.
- No Mermaid JavaScript renderer dependency.
- No public workflow-builder API or browser-widget workflow simulation API.
- No persistence of raw simulated customer text, prompts, messages, provider
  payloads, tool arguments/results, credentials, tokens, token digests,
  authorization headers, hidden reasoning, or unrestricted transcript content.

## Prerequisites

- Local app can compile and run tests with existing Mix aliases.
- Database migrations through Phase 64 are applied in development and test.
- Tenant and organization workflow-builder pages are working.
- At least one valid `planned_tool_answer` workflow version can be created from
  existing fixtures in tests.
- Admin operator authentication works through existing `/admin` flows.
- Tenant and organization assistants can be prepared in tests using existing
  fixture helpers.
- The implementation agent must complete and validate one sprint before moving
  to the next sprint.

## Sprint 1: Simulation Contract And Safe Projection Boundary

**Goal**: Define the Phase 65 simulation/replay contract and add backend-safe
projection modules that can turn runtime traces into UI-ready graph overlays
without adding UI controls yet.

**Commit**: `docs: plan agentic workflow simulation contract`

**Demo/Validation**:

- A valid compiled `planned_tool_answer` workflow can be simulated through a
  domain module in tests.
- The result includes selected node IDs, selected edge IDs, condition results,
  loop counts, terminal status, context/retrieval/tool policy metadata, and
  approximate budget estimates.
- The result excludes raw prompts, raw messages, raw provider payloads, raw
  tool payloads, credentials, tokens, token digests, authorization headers, and
  hidden reasoning.

### Task 1.1: Add Phase 65 Simulation Contract Doc

- **Location**:
  `docs/agentic-workflow-simulation-trace-audit-contract.md`
- **Description**: Document Phase 65 source of truth, simulation inputs,
  curated scenarios, trace replay semantics, ephemeral detailed trace policy,
  safe audit metadata, graph overlay projection rules, budget estimate rules,
  tenant/organization scope behavior, and non-goals.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract states that detailed simulation traces are ephemeral in Phase 65.
  - Contract states that only safe `Audit.Event` metadata is persisted.
  - Contract states that simulation cannot call live providers, execute real
    tools, write memory, mutate e-commerce data, or authorize activation.
  - Contract references the Phase 66 handoff for eval and rollout gates.
- **Validation**:
  - Proofread the contract.
  - Run `mix format --check-formatted` only if code files are also changed in
    this sprint.
  - Run `git diff --check`.

### Task 1.2: Define App-Managed Simulation Scenarios

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/scenario.ex`
  and related tests under
  `test/agentic_assistant_platform_ve/agentic_workflows/simulation/`
- **Description**: Add a small app-managed scenario catalog for deterministic
  fake-provider paths. Start with `planned_tool_answer` scenarios:
  `fast_answer`, `needs_clarification`, `tool_assessment_success`,
  `unauthorized_tool_call`, `capability_gap`, and `schema_failure`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Scenario IDs, labels, descriptions, and structured runtime inputs are safe
    and bounded.
  - Scenario inputs map to existing `PlannedToolAnswerAdapter.run/2` context
    keys such as `planner_decisions`, `tool_calls`,
    `workflow_state_after_tools`, and `final_answer_validation`.
  - No raw customer-message or prompt bodies are present in scenario data.
  - Unknown scenario IDs fail closed.
- **Validation**:
  - Add focused tests for scenario listing, lookup, payload safety, and unknown
    scenario handling.

### Task 1.3: Add Simulation Runner Boundary

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation.ex`
  or
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/runner.ex`
- **Description**: Add a context-owned runner that accepts an owner scope,
  workflow, workflow version, scenario ID, and bounded options, then compiles
  the selected version and runs the deterministic shadow adapter when the
  workflow shape is supported.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Valid workflow versions can be simulated.
  - Invalid, missing, cross-owner, inactive, or unsupported workflow versions
    fail closed with safe reason codes.
  - Unsupported workflow shapes return a safe `unsupported_simulation_handler`
    result rather than raising.
  - Live chat runtime modules are not invoked.
  - No provider, external HTTP, RAG, live facts, memory write, Oban, or real
    tool side-effect code runs.
- **Validation**:
  - Add tests for tenant owner scope, organization owner scope, cross-owner
    rejection, invalid version rejection, unsupported shape, and successful
    `planned_tool_answer` scenario execution.

### Task 1.4: Add Safe Trace And Graph Overlay Projection

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/projection.ex`
  or a similarly scoped module.
- **Description**: Convert runtime results into a UI-ready projection with
  selected nodes, selected edges, evaluated conditions, terminal status, loop
  counts, compact loop view, expanded step sequence, trace event list, policy
  decisions, tool authorization summary, and safe failure details.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Projection uses only allowed trace keys and existing workflow projections.
  - Projection includes compact and expanded loop data.
  - Projection marks selected edges and evaluated-but-not-selected edges.
  - Projection never includes raw scenario input, prompt bodies, raw messages,
    provider payloads, raw tool arguments/results, credentials, tokens, token
    digests, authorization headers, or hidden reasoning.
  - Projection passes `ArtifactSafety.safe?/1`.
- **Validation**:
  - Add tests for success, failure, unauthorized tool call, context policy
    failure, and trace redaction.

### Task 1.5: Add Approximate Budget Estimate Projection

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/budget_estimate.ex`
- **Description**: Produce clearly labeled approximate estimates from compiled
  workflow limits and metadata: max LLM attempts, planner attempts, tool
  rounds, route refs, token budget fields, cost budget fields, deadline, and
  selected scenario path counts.
- **Dependencies**: Task 1.4.
- **Acceptance Criteria**:
  - Estimate output labels itself as approximate.
  - Estimate does not require provider pricing lookup or live provider calls.
  - Missing cost/token metadata yields safe `unknown` values.
  - Estimate does not decide activation, rollout, or gate status.
- **Validation**:
  - Add tests for complete metadata, partial metadata, missing metadata, and
    selected-path counters.

### Task 1.6: Expose Context API For Simulation

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Add a narrow public API such as
  `simulate_version/5` and `list_simulation_scenarios/2` that wraps the runner
  and preserves owner scoping in the `AgenticWorkflows` context.
- **Dependencies**: Tasks 1.2 through 1.5.
- **Acceptance Criteria**:
  - API accepts owner scope, workflow, version, scenario ID, and bounded opts.
  - API enforces workflow/version ownership through existing context functions
    or equivalent owner checks.
  - API returns safe result maps suitable for LiveView assigns.
  - API does not expose runtime structs directly to LiveView.
- **Validation**:
  - Add context tests for tenant and organization calls, cross-owner access,
    invalid scenario, invalid version, unsupported workflow, and safe result
    metadata.

## Sprint 2: Admin Builder Playground Panel

**Goal**: Add a server-rendered simulation/playground panel to existing tenant
and organization workflow-builder pages using curated scenarios and safe
runtime projections.

**Commit**: `feat: add agentic workflow simulation playground`

**Demo/Validation**:

- On a selected valid workflow version, an operator can pick a curated scenario
  and run a deterministic simulation.
- The page shows terminal status, approximate budget, selected nodes/edges,
  condition results, loop view, context/retrieval policy decisions, and tool
  authorization status.
- The same pages still validate source bundles, show projections, compare
  versions, and activate/rollback as before.

### Task 2.1: Add Simulation State To Tenant Builder LiveView

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
- **Description**: Add assigns and event handlers for scenario selection and
  simulation execution on the existing tenant builder page.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Scenario list is loaded for the selected workflow/version.
  - Selecting a different workflow or version clears stale simulation results.
  - Running simulation calls the `AgenticWorkflows` context API.
  - Invalid or unsupported cases show safe messages.
  - Audit event `admin.agentic_workflow.simulate` is recorded with safe tenant
    metadata only.
- **Validation**:
  - Add/extend LiveView tests for tenant scenario selection, simulation run,
    stale-result clearing, safe error display, and audit metadata redaction.

### Task 2.2: Add Simulation State To Organization Builder LiveView

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
- **Description**: Mirror tenant simulation behavior for organization catalog
  workflows while preserving organization owner scope and trusted knowledge
  scope boundaries.
- **Dependencies**: Tasks 1.6 and 2.1.
- **Acceptance Criteria**:
  - Organization workflow versions never expose tenant workflow versions.
  - Organization simulation metadata includes safe organization identifiers and
    bounded allowed-tenant counts only.
  - Unsupported organization workflow shapes fail closed with a useful safe
    message.
  - Audit event `admin.agentic_workflow.simulate` records safe organization
    metadata without tenant scope expansion.
- **Validation**:
  - Add/extend LiveView tests for organization simulation access, cross-owner
    exclusion, unsupported handler state, and audit metadata redaction.

### Task 2.3: Add Simulation Components

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add reusable HEEx components for scenario selector,
  simulation summary, approximate budget estimate, graph overlay, compact loop
  view, expanded step view, trace event list, context/retrieval policy summary,
  tool authorization summary, and safe error/empty/loading states.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - Components use semantic HTML, accessible labels, visible focus states, and
    dense admin layout conventions.
  - Components are responsive for narrow and wide admin layouts.
  - Selected edges and selected nodes are distinguishable without relying only
    on color.
  - Long node IDs, edge IDs, refs, hashes, and labels wrap safely.
  - Empty, unsupported, failed, and success states are all represented.
  - No nested-card-heavy design or decorative graph renderer is introduced.
- **Validation**:
  - Add LiveView assertions for key data attributes such as
    `data-workflow-simulation`, `data-simulation-graph-overlay`,
    `data-simulation-compact-loop`, and `data-simulation-trace`.
  - Run focused LiveView tests.

### Task 2.4: Preserve URL-Backed Selection Where Useful

- **Location**:
  tenant/organization builder LiveViews and tests.
- **Description**: Add URL-backed query params for selected scenario if it
  improves refresh/share behavior, using `push_patch/2` and `handle_params/3`
  patterns already used by version diff. Do not put raw simulation inputs or
  detailed trace data in URLs.
- **Dependencies**: Tasks 2.1 through 2.3.
- **Acceptance Criteria**:
  - Scenario ID may be preserved in the URL.
  - Simulation result itself is not stored in the URL.
  - Invalid scenario params fail closed to a default or empty state.
  - Existing workflow/version/diff query params continue to work.
- **Validation**:
  - Add `render_patch/2` tests for valid scenario params, invalid scenario
    params, and workflow/version changes.

### Task 2.5: Add Safe Admin Audit For Playground Actions

- **Location**:
  tenant/organization builder LiveViews or a small helper module if duplication
  becomes meaningful.
- **Description**: Record safe audit events when operators run simulations.
  Persist only workflow/version/scenario refs, owner scope, terminal status,
  result status, selected node/edge counts, event count, and approximate budget
  summary labels.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - Audit metadata passes existing sanitizer expectations.
  - Audit metadata excludes Mermaid source, source bundle JSON, compiled JSON,
    trace event payloads, raw prompts, raw messages, provider payloads, tool
    payloads, tool arguments/results, credentials, tokens, token digests,
    authorization headers, and hidden reasoning.
  - Failed simulations are auditable through safe reason codes.
- **Validation**:
  - Add tests asserting audit event count and redaction for success and failure
    simulations.

## Sprint 3: Safe Trace Replay And Step Audit Details

**Goal**: Add safe replay of simulation traces and safe historical workflow
metadata, then expose step-level audit details in the builder without raw
payload reconstruction.

**Commit**: `feat: add safe workflow trace replay`

**Demo/Validation**:

- An operator can inspect the latest ephemeral simulation trace in compact and
  expanded views.
- An operator can replay a safe trace metadata payload or selected safe
  historical workflow metadata when available.
- Replay shows graph overlays, selected edges, condition outcomes, loop counts,
  terminal status, and safe step-level details.

### Task 3.1: Define Replay Input Contract

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/replay.ex`
  and `docs/agentic-workflow-simulation-trace-audit-contract.md`
- **Description**: Define the exact safe replay input shape. Accept only
  bounded trace metadata shaped like `Runtime.Trace.metadata/1` or
  `Runtime.Trace.workflow_metadata/2`; reject anything containing unsafe keys
  or values.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Replay accepts safe selected node IDs, edge IDs, condition results, loop
    counts, terminal status, event count, graph hash, compiled hash, and
    workflow version public ID.
  - Replay rejects raw prompts, messages, provider payloads, tool payloads,
    credentials, tokens, token digests, authorization headers, hidden reasoning,
    unknown overlong strings, unbounded lists, and unbounded maps.
  - Replay never re-executes providers or tools.
- **Validation**:
  - Add tests for valid replay metadata, unsafe keys, oversized metadata,
    workflow/version mismatch, and graph hash mismatch.

### Task 3.2: Build Replay Projection Against Selected Version

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/simulation/replay_projection.ex`
  or the Sprint 1 projection module.
- **Description**: Overlay replay metadata onto the selected workflow version's
  safe graph projection. Mark replayed nodes/edges, missing graph entities,
  hash mismatches, and terminal state.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Replay is tied to the selected immutable workflow version.
  - Hash or workflow-version mismatches show safe warnings and never silently
    claim parity.
  - Missing nodes/edges show safe `unavailable_in_selected_version` markers.
  - Projection passes artifact safety.
- **Validation**:
  - Add tests for same-version replay, old-version replay, missing edge, hash
    mismatch, and safe warnings.

### Task 3.3: Add Step-Level Audit Panel

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
  plus tenant/organization LiveViews if events are needed.
- **Description**: Add an operator-facing step audit panel that shows replayed
  step rows: node, node kind, agent/tool/policy refs, condition results, loop
  counts, terminal status, tool authorization status, blocked reason, and safe
  status.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Step detail is useful without exposing raw payloads.
  - Failed and blocked steps are visually distinct and accessible.
  - Empty replay state and unsupported replay state are clear.
  - Step list remains bounded.
- **Validation**:
  - Add LiveView tests for safe rendered step details and unsafe payload
    absence.

### Task 3.4: Add Safe Historical Metadata Replay Hook

- **Location**:
  likely `AgenticWorkflows` context plus admin builder LiveViews.
- **Description**: If existing attempts, workflow snapshots, or audit metadata
  contain safe workflow runtime metadata, provide a bounded way to replay that
  metadata against a selected version. If not enough safe metadata exists,
  render a clear unavailable state and keep this path ready for Phase 67.
- **Dependencies**: Tasks 3.1 through 3.3.
- **Acceptance Criteria**:
  - Existing historical metadata is queried through tenant/organization-safe
    context functions only.
  - No raw turn content, transcript text, provider payloads, or tool payloads
    are fetched for the builder.
  - Absence of compatible metadata is treated as normal and safe.
  - Replay action records safe `admin.agentic_workflow.trace_replay` metadata.
- **Validation**:
  - Add tests for unavailable state, safe historical metadata projection when
    fixture data exists, and cross-owner rejection.

## Sprint 4: Regression Safety, Browser QA, And Documentation Handoff

**Goal**: Harden the simulation surface, verify browser behavior, update docs
and roadmap status, and prepare the handoff to Phase 66 eval/rollout gates.

**Commit**: `test: verify workflow simulation playground`

**Demo/Validation**:

- Focused backend simulation tests pass.
- Focused admin LiveView tests pass.
- Browser QA validates the main tenant builder simulation path and at least one
  organization builder path or unsupported-state path.
- Docs describe Phase 65 completion output and Phase 66 handoff.

### Task 4.1: Add Security Regression Tests

- **Location**:
  `test/agentic_assistant_platform_ve/agentic_workflows/simulation/` and
  `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- **Description**: Add regression tests for unsafe payload injection, long
  metadata, unknown keys, raw prompt/message/provider/tool payload attempts,
  cross-owner access, invalid workflow versions, unsupported workflow shapes,
  organization knowledge-scope boundaries, and no live-runtime migration.
- **Dependencies**: Sprints 1 through 3.
- **Acceptance Criteria**:
  - Unsafe values are rejected or redacted before reaching LiveView assigns.
  - Audit metadata remains bounded and safe.
  - Live chat workflow contract remains unchanged.
  - Organization simulation cannot expand retrieval scope.
- **Validation**:
  - Run focused backend and LiveView tests.

### Task 4.2: Run Focused Native Checks

- **Location**: repository root.
- **Description**: Run the narrowest meaningful test commands after each
  implementation sprint and a broader gate after the final sprint.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Focused simulation tests pass.
  - Focused workflow builder LiveView tests pass.
  - Project precommit passes or any environment limitation is documented.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/simulation`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - `mix precommit`

### Task 4.3: Run Token-Efficient Browser QA

- **Location**:
  existing repo browser QA setup or `.qa/web` if no project-specific harness
  exists.
- **Description**: Use deterministic browser QA after native checks to verify
  the user-visible admin simulation flow. Keep output compact and store full
  artifacts outside chat.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Browser QA covers loading the tenant builder, selecting a workflow version,
    selecting a scenario, running simulation, viewing graph overlay, viewing
    compact/expanded loop data, and verifying no obvious layout breakage.
  - Browser QA covers organization builder simulation or unsupported simulation
    state.
  - Failure artifacts are captured only on failure.
- **Validation**:
  - Run existing project browser QA if present.
  - Otherwise follow `token-efficient-web-qa` harness with local app URL and
    Chromium first, Firefox fallback if Chromium is unavailable.
  - Report pass/fail counts, failed test names, first useful error line, and
    artifact paths.

### Task 4.4: Update Roadmap And Phase Docs

- **Location**:
  `docs/plans/agentic-workflow-builder-roadmap.md`,
  `docs/agentic-workflow-simulation-trace-audit-contract.md`, and this plan.
- **Description**: After implementation, update the roadmap Phase 65 section
  from planned to complete, list completed output, and document the Phase 66
  handoff.
- **Dependencies**: Tasks 4.1 through 4.3.
- **Acceptance Criteria**:
  - Roadmap accurately states what Phase 65 completed.
  - Still-deferred items remain clear: eval gates, rollout gates, live chat
    migration, production seed, prompt editing, approval decisions, and
    side-effecting tools.
  - Contract and plan do not claim more than implementation delivered.
- **Validation**:
  - Proofread changed docs.
  - Run `git diff --check`.

### Task 4.5: Final Review Gate

- **Location**: repository diff.
- **Description**: Review the full diff for context boundaries, tenant/org
  scoping, trace safety, UI behavior, tests, docs, and rollout compatibility.
- **Dependencies**: Tasks 4.1 through 4.4.
- **Acceptance Criteria**:
  - No business logic lives only in LiveViews.
  - No unsafe payloads are exposed in assigns, HEEx, logs, audit metadata,
    tests, fixtures, or browser payloads.
  - No live runtime migration occurred.
  - No new dependency was added for graph rendering.
  - Simulation remains deterministic and fake-provider only.
- **Validation**:
  - Produce a concise PASS/FAIL Review Gate covering behavior, tools and
    approvals, state and privacy, tests/evals, observability, rollout,
    browser QA, and residual risks.

## Testing Strategy

Run checks incrementally by sprint:

- Sprint 1:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/simulation`
- Sprint 2:
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/simulation`
- Sprint 3:
  - replay-focused tests under
    `test/agentic_assistant_platform_ve/agentic_workflows/simulation/`
  - `mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
- Sprint 4:
  - `mix precommit`
  - token-efficient browser QA for tenant and organization builder paths.

Security-sensitive test cases must cover:

- cross-tenant workflow/version rejection
- tenant workflow rejected from organization builder and vice versa
- invalid workflow version cannot execute simulation
- unsupported workflow shape fails closed
- unsafe scenario/replay metadata rejected or redacted
- raw prompts/messages/provider/tool payload strings absent from projections,
  audit events, and rendered HTML
- tool authorization traces show safe names/statuses but not raw arguments
- organization allowed-tenant metadata is bounded and server-derived
- selected edge and selected node overlays remain bounded
- live chat runtime contract remains unchanged

## Browser QA Strategy

Phase 65 changes browser-facing admin UX, so browser proof is required after
native Mix checks.

Use token-efficient browser QA:

- Prefer existing project browser QA if already present.
- Otherwise use the generic `.qa/web` harness from `token-efficient-web-qa`.
- Start with Chromium against the local dev server.
- Fall back to Firefox only if Chromium is unavailable.
- Keep output compact: pass/fail counts, failed test names, first useful error
  line, and artifact paths.
- Capture screenshots/traces/videos only on failure.

Minimum browser path coverage:

- Tenant builder page loads with selected valid workflow version.
- Scenario selector is visible and keyboard reachable.
- Running `fast_answer` simulation shows terminal status and selected edges.
- Running `tool_assessment_success` shows tool authorization summary and loop
  details.
- Organization builder page shows simulation panel or unsupported-state panel
  without cross-owner data leakage.
- Narrow viewport does not cause overlapping text or unusable controls.

## Deployment And Rollout Notes

- Phase 65 should be deployable without data migration if detailed simulation
  traces remain ephemeral and only `Audit.Event` metadata is persisted.
- If implementation discovers a need for durable simulation records, that
  should be split into a separate migration task with retention, redaction,
  backfill, indexes, cleanup, and rollback analysis before implementation.
- No feature should alter the live chat runtime path.
- No active assignment behavior should change.
- No eval or rollout gate should block activation in Phase 65.
- The simulation panel can be hidden or disabled for unsupported workflow
  versions without affecting existing builder actions.

## Potential Risks And Gotchas

- **Trace replay may imply data reconstruction**: Mitigate by defining replay
  as safe metadata overlay only. Never fetch raw historical messages or
  provider/tool payloads for the builder.
- **Ephemeral simulation traces may be lost on navigation**: Accept this in
  Phase 65. Persist only safe audit metadata. If durable traces become a product
  need, create a separate retention and schema plan.
- **Scenario overrides could become raw transcript input**: Keep overrides
  structured, allowlisted, bounded, and redacted. Avoid free-form customer
  message input in Phase 65.
- **Graph overlay could become a frontend dependency project**: Keep overlay
  server-rendered. Defer Mermaid renderer dependency, CSP, assets, and browser
  QA to a later plan if needed.
- **Simulation could be mistaken for eval approval**: Label estimates and
  simulation outputs clearly. Do not block activation or alter rollout behavior
  until Phase 66.
- **Organization workflows can accidentally expand retrieval scope**: Derive
  all organization scope metadata from trusted runtime scope and show only safe
  bounded counts.
- **Tool traces can leak arguments**: Use argument hashes or field names only.
  Tests must assert raw tool argument values are absent.
- **LiveView assigns can leak unsafe data even if HEEx does not render it**:
  Return only safe projections from context APIs; do not assign raw runtime
  structs or raw trace metadata.
- **Unsupported workflow shapes may fail noisily**: Provide safe
  unsupported-handler states and tests.
- **Budget estimates can look authoritative**: Label estimates as approximate
  and do not use them for gates.

## Rollback Plan

- Revert Phase 65 code changes in `AgenticWorkflows` simulation modules,
  workflow-builder LiveViews, components, and tests.
- Remove the simulation panel from existing builder pages while preserving
  Phase 64 upload, preview, diff, activation, and rollback behavior.
- Keep or revert documentation updates depending on whether implementation was
  shipped.
- No database rollback is expected if Phase 65 avoids new tables and only
  writes existing safe `Audit.Event` rows.
- If a future implementation adds a migration despite this plan, that task must
  include its own migration rollback and data-retention cleanup steps.

## Handoff To Phase 66

Phase 65 should hand Phase 66:

- safe simulation result projections
- safe graph overlays and trace replay projections
- approximate budget estimate projections
- scenario catalog and scenario execution results
- audit event metadata for simulation and trace replay
- explicit remaining gaps for golden eval tasks, eval reports, activation
  blocking, rollout gates, canary controls, kill switches, and rollback
  criteria

Phase 66 should decide how simulation evidence relates to required evals and
activation gates. Phase 65 should not guess or pre-implement that policy.
