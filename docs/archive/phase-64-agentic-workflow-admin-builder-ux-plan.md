# Plan: Phase 64 Agentic Workflow Admin Builder UX, Preview, Upload, And Diff

**Generated**: 2026-07-02
**Estimated Complexity**: High / Security-Sensitive Admin LiveView UX,
Workflow Activation Controls, Browser QA Required
**Status**: Complete
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 64 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, Phase 58 source-bundle and compiler contract,
Phase 59 persistence/versioning/assignment model, Phase 60 schema-routing
validation, Phase 61 shadow runtime engine, Phase 62 tool registry and
approval hardening, and Phase 63 context, memory, and retrieval policy
integration.

This phase should build the first operator-facing admin builder UX for
owner-scoped agentic workflows. The UX should let an owner operator inspect
tenant and organization workflow definitions, upload or paste Mermaid plus
sidecar JSON source bundles, run server-side validation, create reviewable
workflow-version snapshots, inspect safe structured previews, compare versions,
and activate or roll back valid workflow versions through the existing
assignment APIs.

Phase 64 must remain an admin UX and workflow-version management phase. It
must not migrate live chat execution to persisted workflow assignments. The
current storefront `planned_tool_answer` runtime remains the live path until
Phase 67 or a later explicit migration phase proves parity and flips adoption.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

The following decisions were confirmed on 2026-07-02 and are the Phase 64
implementation boundary:

- Owner scope: **tenant and organization workflow-builder surfaces**.
- UI placement: **dedicated scoped LiveView routes**:
  `/admin/tenants/:tenant_id/workflows` and
  `/admin/organizations/:organization_id/workflows`.
- Mermaid preview: **structured preview first**. Show Mermaid source plus
  server-rendered graph, node, edge, policy, schema, tool, prompt-ref, loop,
  and validation panels. Do not add a Mermaid frontend renderer dependency in
  Phase 64.
- Activation and rollback: **include admin activation and rollback UI** using
  existing `AgenticWorkflows.activate_version/4` and
  `AgenticWorkflows.rollback_to_version/4`, with confirmation states and safe
  audit events. Live chat migration remains deferred.
- Source-bundle input: **support both paste/edit textareas and file upload**
  for Mermaid plus sidecar JSON.
- Version diff: **safe structured diff** across Mermaid source, sidecar
  metadata, compiled-workflow summaries, schemas, tool grants, policies, and
  assignment metadata. Do not expose raw prompts, raw customer messages, raw
  provider payloads, raw tool payloads, credentials, tokens, authorization
  headers, token digests, or hidden reasoning.
- Phase boundary: **exclude prompt-body editing, simulation/playground, trace
  replay, eval gates, canary rollout, kill switches, approval-decision
  persistence, side-effecting tools, admin CRUD tools, cart, checkout, order,
  product mutation, support handoff, email, destructive actions, and money
  movement tools**.
- Dependency posture: **no new frontend graph dependency by default**. If a
  future phase adds a Mermaid renderer, it must include a separate dependency,
  CSP, asset, accessibility, and browser-QA plan.

## Why Phase 64 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 63 complete and
then lists Phase 64 as the admin builder UX, preview, upload, and diff phase.

Phase 64 is now the right next phase because:

- Phase 58 established the source bundle: Mermaid graph plus sidecar JSON.
- Phase 59 persisted owner-scoped workflow definitions, immutable versions,
  active assignments, activation history, and rollback primitives.
- Phase 60 validates workflow-owned JSON schemas, schema-driven edge
  predicates, and downstream context mappings.
- Phase 61 compiles validated workflow contracts into shadow-runtime structs
  and proves fake-provider parity for representative `planned_tool_answer`
  paths.
- Phase 62 validates tool registry entries, tool grants, approval metadata,
  side-effect classes, and safe tool authorization projections.
- Phase 63 exposes context, memory, retrieval, manifest, and workflow-state
  policy as safe workflow-version metadata.
- Operators now need a browser surface to inspect, validate, compare, activate,
  and roll back these artifacts before later phases add simulation, eval gates,
  staged rollout, and current-runtime migration.

## Phase 57 To Phase 63 Context To Preserve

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
  approvals, or privileged actions.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is human-readable topology and safe audit context.
- Compiled workflow JSON is the backend execution artifact.
- Runtime audit must reference immutable workflow versions, never mutable
  workflow rows.
- Workflow versions may be persisted as `pending`, `valid`, or `invalid`, but
  execution and activation must require `valid`.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, hidden
  reasoning, and unrestricted transcript content must not be stored in runtime
  state, trace metadata, validation reports, workflow artifacts, tests,
  fixtures, logs, LiveView assigns, browser payloads, or admin previews.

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

Existing builder backend:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable workflow versions, validation, activation, active assignment
  resolution, and rollback.
- `AgenticWorkflows.validate_and_create_version/3` validates source-bundle
  artifacts before creating valid or invalid workflow-version snapshots.
- `AgenticWorkflows.activate_version/4` and
  `AgenticWorkflows.rollback_to_version/4` already enforce valid workflow
  versions, active owners, active assistants, supported assistant surfaces, and
  owner scope.
- `AgenticWorkflows.resolve_active_version/4` already resolves active
  assignments for tenant `storefront` and organization `organization_catalog`
  runtime scopes.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety` rejects unsafe
  prompt, message, provider, tool, credential, token, authorization, and hidden
  reasoning payloads before persistence.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator`
  validates source-bundle metadata only. Its boundary does not execute workflow
  nodes, invoke LLM providers, run tools, authorize data access, or assemble
  prompts.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport` emits safe
  validation reports for admin UI and API clients.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler` compiles
  validated `compiled_workflow_json` into runtime structs for shadow use.

Existing owner and assistant scope:

- Tenant workflow ownership uses `AgenticAssistantPlatformVe.Tenants.Scope`
  and active tenant e-commerce assistants.
- Organization workflow ownership uses
  `AgenticAssistantPlatformVe.Organizations.Organization` and active
  organization catalog assistants.
- `AgenticAssistantPlatformVe.Assistants.RuntimeScope` can derive tenant and
  organization runtime scopes for assignment activation and active-version
  resolution.
- Organization retrieval scope must come from trusted assistant knowledge
  scope, never artifact-provided tenant IDs.

Existing admin UI:

- Admin LiveViews use `<Layouts.app flash={@flash} current_operator=...>` and
  existing `AdminComponents`.
- Tenant workspace routes run through the `:admin_tenant` live session and
  `AgenticAssistantPlatformVeWeb.Admin.TenantWorkspace.OnMount`.
- Organization admin routes currently live under the global admin live session.
- Operator actions can be audited through
  `AgenticAssistantPlatformVeWeb.AdminAudit.record_socket/3` and
  `AgenticAssistantPlatformVe.Audit.record/3`.
- `Audit.safe_metadata/1` drops sensitive metadata keys and bounds scalar
  values, but Phase 64 must still avoid passing unsafe data into audit
  metadata.

Existing frontend and test stack:

- Phoenix `~> 1.8.5`, Phoenix LiveView `~> 1.1.0`, Tailwind v4, DaisyUI, and
  esbuild are already configured.
- `assets/package.json` has `build:css`, `build:css:min`, and `typecheck`.
- There is no Mermaid runtime dependency today.
- LiveView tests already exist under
  `test/agentic_assistant_platform_ve_web/live/admin/`.
- Builder backend tests already exist under
  `test/agentic_assistant_platform_ve/agentic_workflows/`.

Current documentation checked for planning:

- Local contracts listed in the roadmap and `docs/agent-context.md`.
- Phoenix LiveView 1.1 documentation via Context7 for `allow_upload/3`,
  `consume_uploaded_entries/3`, form event handling, `push_patch/2`, and
  `render_patch/2` test behavior.
- Local Phoenix skill references for LiveView boundaries, testing, browser QA,
  and git workflow.

## Accepted Design Decisions For Phase 64

- Add the admin builder as Phoenix LiveView pages, not a React or Vite island.
- Reuse `AdminComponents`, existing app shell, verified routes, LiveView forms,
  and Phoenix upload APIs.
- Use dense, utility-first admin UX. Prioritize scanability, validation
  evidence, safe metadata, and clear operator actions over decorative graph
  rendering.
- Treat pasted or uploaded source as unsafe until server validation succeeds.
  Do not persist, audit, log, or re-render unsafe uploaded content. Return safe
  validation reports and clear unsafe form inputs when needed.
- Show persisted Mermaid source only for workflow versions that already passed
  artifact safety and persistence validation.
- Do not expose prompt bodies or raw operational payloads in LiveView assigns,
  HEEx, DOM data attributes, localStorage, sessionStorage, logs, telemetry,
  flash messages, audit metadata, validation issues, or browser events.
- Keep business rules in `AgenticWorkflows` or workflow-builder domain modules.
  LiveViews should parse UI events, call context/domain functions, assign safe
  projections, and render.
- Add any new read-model or diff logic under the `AgenticWorkflows` bounded
  context unless it is purely presentational.
- Use existing `Audit.Event` for Phase 64 operator-visible workflow actions.
  Do not add a new audit table unless implementation proves the existing event
  shape cannot represent safe tenant and organization actions.
- Activation and rollback UI are assignment changes only. They must not switch
  live chat execution to the persisted workflow runtime.

## Explicit Non-Goals

- No live chat migration to persisted workflow assignments.
- No production or staging bootstrap seed for `planned_tool_answer`.
- No eval gates, rollout gates, canary controls, or kill switches.
- No simulation, playground, dry-run execution, trace replay, or graph overlay.
- No prompt-body editing, prompt-body storage, prompt-body preview, or prompt
  registry UI.
- No approval request persistence, reviewer authorization, expiry, revocation,
  replay protection, or approval-decision UI.
- No side-effecting tools, admin CRUD tools, cart, checkout, order mutation,
  product mutation, support handoff, email, destructive actions, or money
  movement tools.
- No Mermaid JavaScript renderer dependency in Phase 64.
- No public or browser-widget workflow-builder APIs.
- No arbitrary code execution from graph nodes.

## Prerequisites

- Local app can compile and run tests with the existing Mix aliases.
- Database migrations through Phase 63 are applied in development and test.
- An owner operator can authenticate into `/admin`.
- Tenant and organization assistant setup works through existing defaults:
  `Assistants.ensure_default_tenant_assistant/1` and
  `Assistants.ensure_default_organization_assistant/1`.
- Canonical source-bundle fixtures are present under
  `docs/diagrams/agentic-workflow-builder/` and
  `docs/fixtures/agentic-workflow-builder/`.
- Implementers must read the exact current contracts before coding:
  `docs/plans/agentic-workflow-builder-roadmap.md`,
  `docs/agentic-workflow-builder-contract.md`,
  `docs/agentic-workflow-source-bundle-and-compiler-contract.md`,
  `docs/agentic-workflow-persistence-versioning-assignment-contract.md`,
  `docs/agentic-workflow-schema-routing-contract.md`,
  `docs/agentic-workflow-tool-registry-approvals-contract.md`, and
  `docs/agentic-workflow-context-memory-retrieval-policy-contract.md`.

## Sprint 1: Owner-Scoped Builder Routes And Safe Read Models

**Goal**: Create the authenticated tenant and organization admin workflow
builder surfaces, backed by safe owner-scoped read-model functions.

**Commit**: `feat: add workflow builder admin routes`

**Demo/Validation**:

- `/admin/tenants/:tenant_id/workflows` loads for an authenticated owner
  operator and lists only that tenant's workflows.
- `/admin/organizations/:organization_id/workflows` loads for an
  authenticated owner operator and lists only that organization's workflows.
- Cross-owner workflow IDs do not render and resolve as not found.
- Pages render through `<Layouts.app>` and match the existing admin shell.
- Execute and validate this sprint before starting Sprint 2.

### Task 1.1: Add Tenant Workflow Builder Route

- **Location**:
  `lib/agentic_assistant_platform_ve_web/router.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`
- **Description**: Add a tenant-scoped LiveView route under the existing
  `:admin_tenant` live session. The LiveView should load `@tenant`,
  `@tenant_workspace`, trusted `Tenants.Scope`, workflow list, selected
  workflow, version list, and current active assignment summary.
- **Dependencies**: Existing tenant workspace routing and
  `AgenticWorkflows.list_workflows/2`.
- **Acceptance Criteria**:
  - Route uses verified route helpers in links.
  - LiveView begins with `<Layouts.app flash={@flash} ...>`.
  - Tenant ID from params is used only to derive trusted `Tenants.Scope`; it is
    not passed directly into unscoped workflow queries.
  - Empty state explains that no workflows exist without implying live runtime
    migration.
- **Validation**:
  - Add LiveView route/render tests for authenticated access, unauthenticated
    redirect, and tenant empty state.

### Task 1.2: Add Organization Workflow Builder Route

- **Location**:
  `lib/agentic_assistant_platform_ve_web/router.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
- **Description**: Add an organization-scoped LiveView route under the
  authenticated admin live session. The LiveView should load `@organization`,
  trusted organization owner scope, workflow list, selected workflow, version
  list, organization catalog assistant summary, and current active assignment
  summary.
- **Dependencies**: Existing organization admin routes and
  `AgenticWorkflows.list_workflows/2`.
- **Acceptance Criteria**:
  - Organization workflow rows are queried with organization owner scope.
  - Tenant workflow IDs cannot be opened through the organization route.
  - Page copy distinguishes organization catalog assistant scope from tenant
    storefront assistant scope.
- **Validation**:
  - Add LiveView route/render tests for organization access, empty state, and
    cross-owner not-found behavior.

### Task 1.3: Add Workflow Builder Components

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add reusable function components for owner summary,
  workflow list, version list, assignment status, safe metadata key/value rows,
  validation summary, and action toolbar.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Components use semantic HTML, labels, visible focus states, and existing
    admin tokens/classes.
  - Cards are used only for repeated items or framed tools; avoid nested cards
    and decorative page-section cards.
  - Long workflow names, schema refs, tool names, and hashes wrap without
    layout overlap at mobile widths.
- **Validation**:
  - Add component tests where the project pattern supports them.
  - Confirm no raw prompt/message/provider/tool payload fields are rendered.

### Task 1.4: Add Owner-Scoped Builder Read Functions

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows.ex`,
  optional `lib/agentic_assistant_platform_ve/agentic_workflows/admin_read_model.ex`
- **Description**: Add the smallest missing context functions needed by the
  UI, such as fetching a workflow by public ID with owner scope, listing
  versions, fetching a version by public ID or number, and resolving the active
  assignment summary for a trusted runtime scope.
- **Dependencies**: Existing persistence and assignment APIs.
- **Acceptance Criteria**:
  - Functions accept trusted owner scopes or runtime scopes, not raw owner IDs.
  - Cross-owner reads return nil or `{:error, :not_found}`.
  - Query output is preloaded and projected enough for UI without N+1s.
  - No sensitive artifact fields are returned to UI helpers unless the version
    is already persisted and artifact-safe.
- **Validation**:
  - Add context tests for tenant owner scope, organization owner scope,
    cross-owner failures, inactive workflow behavior, and active assignment
    summary.

## Sprint 2: Source Bundle Input, Upload, And Validation Preview

**Goal**: Let operators paste or upload Mermaid and sidecar JSON, run
server-side validation, and inspect safe validation results without persisting
unsafe artifacts.

**Commit**: `feat: validate workflow source bundles in admin`

**Demo/Validation**:

- Operator can paste Mermaid source and sidecar JSON.
- Operator can upload `.mmd`/`.mermaid` and `.json` files through LiveView
  uploads.
- Validation succeeds for the canonical `planned_tool_answer` fixture.
- Unsafe prompt/message/token/provider/tool payload input fails closed and is
  not echoed back after validation.
- Execute and validate this sprint before starting Sprint 3.

### Task 2.1: Add Source Bundle Form State

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add paste/edit forms for workflow key, name, version label,
  Mermaid source, sidecar JSON, and optional invalid-review snapshot flag.
- **Dependencies**: Sprint 1 routes and components.
- **Acceptance Criteria**:
  - Textareas have accessible labels and clear validation status regions.
  - Input lengths are bounded before validation work.
  - Raw submitted source is not logged, audited, or included in flash messages.
  - If validation fails due unsafe artifact content, raw inputs are cleared from
    server assigns and only safe issue messages remain.
- **Validation**:
  - LiveView tests for empty submit, malformed JSON, oversized source, unsafe
    artifact content, and successful validation with fixture content.

### Task 2.2: Add LiveView File Uploads

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`
- **Description**: Use LiveView `allow_upload/3` for Mermaid and sidecar files
  with strict file extensions, max entries, and small size limits. Use
  `consume_uploaded_entries/3` to read temp files into bounded strings for
  immediate validation only.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Accept only `.mmd`, `.mermaid`, and `.json` as appropriate.
  - Uploaded files are not copied into `priv/static`, project docs, or durable
    storage by the upload flow.
  - Upload errors are rendered near the upload control.
  - Cancel upload works for both file inputs.
- **Validation**:
  - LiveView upload tests for accepted file, rejected extension, too-large
    file, cancel upload, and validation from uploaded fixture files.

### Task 2.3: Add Validation Preview Function

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows.ex`,
  optional `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_preview.ex`
- **Description**: Add a non-persisting validation preview function wrapping
  `SourceBundleValidator.validate_result/1` and safe projection helpers for UI
  display.
- **Dependencies**: Existing `SourceBundleValidator` and `ValidationReport`.
- **Acceptance Criteria**:
  - Preview validates exactly the same contract path used by
    `validate_and_create_version/3`.
  - Output contains safe validation status, issue count, issue codes,
    issue locations, schema refs, tool grant refs, context/memory/retrieval
    policy summary, approval policy summary, and compiled metadata summary.
  - Output does not contain raw prompts, raw messages, raw provider payloads,
    raw tool payloads, credentials, tokens, hidden reasoning, or unsafe source
    after failure.
- **Validation**:
  - Context tests compare preview output against persisted version validation
    output for fixture input.
  - Security tests assert unsafe keys are absent from preview projection.

### Task 2.4: Create Reviewable Version Snapshots

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- **Description**: Wire successful validation to
  `AgenticWorkflows.validate_and_create_version/3`, allowing valid versions and
  optionally persisted invalid review snapshots when the operator explicitly
  requests that behavior.
- **Dependencies**: Tasks 2.1 through 2.3.
- **Acceptance Criteria**:
  - Valid snapshot creation sets `created_by_id` from the current operator.
  - Invalid snapshot creation requires explicit operator choice and stores only
    safe validation artifacts.
  - Unsafe artifact input is never persisted even when invalid snapshots are
    allowed.
  - Audit event is emitted with safe metadata only.
- **Validation**:
  - LiveView tests for valid snapshot creation, invalid persisted snapshot,
    unsafe rejection, operator ID assignment, and audit event creation.

## Sprint 3: Structured Graph, Contract, And Policy Preview

**Goal**: Provide a useful builder preview without adding a frontend Mermaid
renderer dependency.

**Commit**: `feat: preview workflow graph metadata`

**Demo/Validation**:

- Current `planned_tool_answer` version shows a structured preview of graph
  topology, agents, operations, edge conditions, schemas, prompts, tools,
  loop caps, context/memory/retrieval policy, approval requirements, and
  terminal states.
- Validation issues link visually to safe node, edge, or policy locations when
  available.
- No raw operational payloads appear in browser HTML.
- Execute and validate this sprint before starting Sprint 4.

### Task 3.1: Add Safe Workflow Projection Module

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_projection.ex`
- **Description**: Build a safe projection from persisted workflow versions and
  validation preview output into UI-ready maps for summary, topology, agents,
  operations, schemas, prompts, tool grants, policies, and validation issues.
- **Dependencies**: Sprint 2 validation preview.
- **Acceptance Criteria**:
  - Projection is deterministic and sorted for stable diffs and tests.
  - Projection includes safe IDs, labels, hashes, versions, counts, status
    labels, side-effect classes, approval requirements, and issue codes.
  - Projection excludes sensitive keys and values by design, not only by
    template omission.
- **Validation**:
  - Unit tests for fixture projection, missing fields, malformed artifacts, and
    sensitive-key rejection.

### Task 3.2: Render Mermaid Source Safely

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Render persisted Mermaid source in a read-only code block
  with copy support only for persisted artifact-safe versions. Preview newly
  uploaded Mermaid source only after successful validation.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - No `raw/1` rendering or unescaped HTML injection.
  - Mermaid source is treated as text, not executable markup.
  - Copy control uses the existing safe copy event pattern and status regions.
- **Validation**:
  - Component or LiveView tests assert escaped graph source and no script
    execution strings render as HTML.

### Task 3.3: Render Structured Graph Panels

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Render accessible tables or compact lists for nodes, edges,
  edge conditions, agent bindings, operation nodes, terminal states, loop caps,
  fallback paths, and validation issue locations.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Panels remain usable at 1280px, 768px, and 375px widths.
  - Long names and hashes wrap without overlap or horizontal page scroll.
  - Status is not conveyed by color alone.
  - Empty sections have concise explanations.
- **Validation**:
  - LiveView tests for populated and empty projections.
  - Browser QA in a later sprint verifies responsive layout.

### Task 3.4: Render Policy And Grant Panels

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Render safe context, memory, retrieval, manifest projection,
  tool grant, side-effect class, approval policy, retry, timeout, token, and
  budget summaries.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Context and retrieval panels show policy metadata and trusted scope
    warnings without revealing raw context, transcript, query, or retrieved
    text.
  - Tool panels show grants and approval requirements without tool arguments or
    tool results.
  - Prompt panels show refs, versions, hashes, and selected/omitted reasons
    only, never prompt bodies.
- **Validation**:
  - Projection and LiveView tests assert sensitive payloads are absent.

## Sprint 4: Safe Version Diff And Review Workflow

**Goal**: Let operators compare workflow versions safely before activation or
rollback.

**Commit**: `feat: compare workflow versions safely`

**Demo/Validation**:

- Operator can select two versions of the same owner-scoped workflow and view a
  safe structured diff.
- Diff calls out graph, schema, prompt-ref, tool-grant, policy, validation,
  and assignment-relevant changes.
- Invalid and valid versions can be compared, but only valid versions can be
  activation candidates.
- Execute and validate this sprint before starting Sprint 5.

### Task 4.1: Add Safe Version Diff Module

- **Location**:
  `lib/agentic_assistant_platform_ve/agentic_workflows/version_diff.ex`
- **Description**: Compare two safe workflow projections and return grouped
  changes for graph topology, node bindings, edge predicates, schemas, prompts,
  tools, policies, validation status, hashes, and compiler metadata.
- **Dependencies**: Sprint 3 projection module.
- **Acceptance Criteria**:
  - Diff accepts only versions already verified under the same owner-scoped
    workflow.
  - Diff output is grouped by review-relevant category.
  - Diff output contains safe metadata only.
  - Added, removed, changed, and unchanged counts are stable and testable.
- **Validation**:
  - Unit tests for same-version diff, changed schema ref, changed tool grant,
    changed policy, invalid version, and cross-owner rejection.

### Task 4.2: Add Diff Controls To LiveViews

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add version selectors, URL-backed query params, and
  `push_patch/2` navigation for selecting a base and comparison version.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Selected versions survive refresh/back navigation.
  - Invalid version IDs fail closed to a safe not-found or validation message.
  - Version selectors are keyboard usable and labeled.
- **Validation**:
  - LiveView tests with `render_patch/2` for diff query params and invalid
    selector values.

### Task 4.3: Render Diff Summary And Details

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Render a dense summary and expandable category sections for
  safe diff groups.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Diff highlights activation-relevant changes such as schema, tool grants,
    approval policy, budget caps, context scope, and terminal behavior.
  - Raw JSON text diff is not the primary interface.
  - Diff has clear empty and same-version states.
- **Validation**:
  - LiveView tests for meaningful changed and unchanged diff output.
  - Security tests assert sensitive keys are absent from rendered diff.

### Task 4.4: Add Review Snapshot Status UX

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Show whether a version is pending, valid, invalid, active,
  replaced, rollback candidate, or blocked from activation.
- **Dependencies**: Sprint 4 diff and Sprint 1 assignment summary.
- **Acceptance Criteria**:
  - Status labels are backed by persisted workflow/version/assignment state.
  - Invalid versions explain why activation is unavailable without leaking
    unsafe validation content.
  - UI does not imply eval-gate approval, rollout safety, or live-runtime
    parity.
- **Validation**:
  - LiveView tests for valid, invalid, active, replaced, and no-assignment
    states.

## Sprint 5: Activation, Rollback, Audit Events, And Browser QA

**Goal**: Allow explicit operator activation and rollback of valid workflow
versions through existing assignment APIs, with safe audit events and browser
proof.

**Commit**: `feat: activate workflow versions from admin`

**Demo/Validation**:

- Operator can activate a valid tenant storefront workflow version.
- Operator can activate a valid organization catalog workflow version.
- Operator can roll back to a previous valid version.
- Invalid versions, inactive workflows, inactive assistants, and unsupported
  surfaces cannot be activated.
- Audit events record upload, validation snapshot, activation, and rollback
  actions with safe metadata only.
- Browser QA passes for tenant and organization builder flows.
- Execute and validate this sprint before marking Phase 64 complete.

### Task 5.1: Add Activation Confirmation UX

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add explicit activation confirmation controls for valid
  versions. Tenant surface should use `storefront`; organization surface should
  use `organization_catalog`; environment should default consistently with the
  existing assignment API until rollout phases refine it.
- **Dependencies**: Sprints 1 through 4.
- **Acceptance Criteria**:
  - Activation action requires an explicit confirmation event.
  - UI displays the current active version, target version, environment, and
    rollout scope before submitting.
  - Invalid versions have disabled activation controls with explanation.
  - Success updates assignment summary without full page reload.
- **Validation**:
  - LiveView tests for activation happy path, invalid version blocked,
    cross-owner blocked, inactive assistant blocked, and UI refresh after
    activation.

### Task 5.2: Add Rollback Confirmation UX

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/components.ex`
- **Description**: Add rollback controls that call
  `AgenticWorkflows.rollback_to_version/4` for prior valid versions under the
  same owner and surface.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Rollback is represented as assignment replacement, not mutation of old
    workflow-version rows.
  - The previous active assignment is marked replaced by the existing context
    API behavior.
  - UI distinguishes rollback from live chat runtime migration.
- **Validation**:
  - LiveView tests for rollback happy path, rollback to invalid blocked,
    rollback across owner blocked, and replaced assignment summary.

### Task 5.3: Add Safe Audit Events

- **Location**:
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/tenant_live.ex`,
  `lib/agentic_assistant_platform_ve_web/live/admin/workflow_builder/organization_live.ex`,
  `lib/agentic_assistant_platform_ve_web/admin_audit.ex`,
  `lib/agentic_assistant_platform_ve/audit.ex` if helper changes are needed
- **Description**: Record operator-visible workflow actions through existing
  audit infrastructure.
- **Dependencies**: Sprints 2 and 5 activation/rollback events.
- **Acceptance Criteria**:
  - Audit actions include stable names such as
    `admin.agentic_workflow.validate`,
    `admin.agentic_workflow.version.create`,
    `admin.agentic_workflow.activate`, and
    `admin.agentic_workflow.rollback`.
  - Metadata includes safe owner type, tenant or organization ID, workflow
    public ID, version public ID, version number, validation status,
    assignment surface, environment, rollout scope, and issue counts.
  - Metadata does not include Mermaid source, sidecar JSON, compiled workflow
    JSON, prompt refs with bodies, prompt bodies, messages, provider payloads,
    tool payloads, credentials, tokens, token digests, authorization headers,
    hidden reasoning, or uploaded file contents.
- **Validation**:
  - Tests assert audit rows are created for validation snapshot, activation,
    and rollback.
  - Tests assert sensitive keys are dropped or never passed.

### Task 5.4: Add Browser QA Coverage

- **Location**:
  `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`,
  optional `.qa/web/` only if the project does not already have a browser QA
  harness
- **Description**: Add deterministic browser-facing QA for tenant and
  organization builder pages after native LiveView tests pass.
- **Dependencies**: Complete Phase 64 UI.
- **Acceptance Criteria**:
  - Targeted smoke covers page load, empty state, populated state, validation
    errors, valid preview, diff selector, activation confirmation, rollback
    confirmation, mobile width, desktop width, console, and network.
  - Full browser artifacts are saved only on failure and summarized compactly.
  - Browser QA uses local seeded data, not production credentials.
- **Validation**:
  - Run focused LiveView tests first.
  - Run browser QA through existing tooling or the token-efficient generic
    harness if no repo-specific browser QA exists.

### Task 5.5: Final Documentation And Roadmap Handoff

- **Location**:
  `docs/plans/agentic-workflow-builder-roadmap.md`,
  `docs/agent-context.md`,
  optional `docs/agentic-workflow-builder-contract.md` only for clarifying
  Phase 64 UX boundary notes
- **Description**: Update the roadmap status and agent context map after
  implementation completes. Do not mark Phase 64 complete until tests and
  browser QA are done.
- **Dependencies**: Tasks 5.1 through 5.4.
- **Acceptance Criteria**:
  - Roadmap lists completed Phase 64 output and remaining deferrals.
  - `docs/agent-context.md` points to the Phase 64 plan and any new admin UX
    contract or fixture paths.
  - Phase 65 handoff notes remain focused on simulation, trace replay, and
    audit overlays.
- **Validation**:
  - Run `git diff --check`.
  - Proofread changed docs for broken paths and stale status labels.

## Testing Strategy

Focused backend tests:

- `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- New tests for safe preview, projection, and version diff modules.
- Existing artifact safety tests for prompt/message/provider/tool/token
  rejection.

Focused LiveView tests:

- New `test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs`
  or separate tenant/organization test files if the module size is clearer.
- Authenticated and unauthenticated route behavior.
- Tenant and organization owner scoping.
- Empty, populated, validation-error, valid-preview, invalid snapshot,
  version-diff, activation, rollback, and audit-event states.
- LiveView upload tests for accepted files, rejected files, cancel upload, and
  validation from uploaded fixture content.
- `render_patch/2` tests for URL-backed version/diff selectors.

Security tests:

- Cross-owner workflow, version, and assignment access fails closed.
- Invalid workflow versions cannot activate.
- Unsafe artifacts are rejected before persistence.
- Unsafe pasted/uploaded content is not echoed into server-rendered HTML after
  failure.
- Audit metadata excludes source, prompt, message, provider, tool, credential,
  token, authorization, and hidden-reasoning payloads.
- Browser-visible payloads contain safe projections only.

Browser QA:

- Required because Phase 64 changes admin LiveViews, forms, uploads,
  navigation, confirmations, and responsive UI.
- Start with project-native LiveView tests, then run a targeted browser smoke
  for tenant and organization builder flows.
- Check desktop and mobile widths, validation errors, activation confirmation,
  rollback confirmation, console, network, focus order, labels, and no obvious
  overlap or clipping.

Suggested validation ladder per sprint:

```bash
mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs
mix test test/agentic_assistant_platform_ve/agentic_workflows
mix test test/agentic_assistant_platform_ve_web/live/admin/workflow_builder_live_test.exs
cd assets && npm run typecheck
mix format --check-formatted
mix compile --warnings-as-errors
mix precommit
```

Use the narrowest meaningful command while developing, then run
`mix precommit` before Phase 64 handoff unless the environment cannot support
it. If browser QA tooling is unavailable, report the exact limitation and the
local command or harness setup needed.

## Deployment And Rollout Notes

- Phase 64 should not require a database migration unless implementation finds
  a missing read or audit capability that cannot be represented safely with
  existing tables. Avoid schema changes by default.
- Activation and rollback create assignment rows through existing APIs. They
  do not change live chat runtime behavior until Phase 67.
- Use feature visibility through admin navigation only after the route is
  adequately tested. If needed, add a simple runtime config flag for exposing
  navigation links, but do not hide authorization behind UI visibility.
- No new external service calls should be introduced.
- No provider, tool, embedding, RAG, or LLM calls should run from the builder
  upload, preview, diff, activation, or rollback path.
- Uploaded files should be read from LiveView temporary upload paths and then
  discarded. Do not copy uploads to durable storage.

## Potential Risks And Gotchas

- **Unsafe source echo**: Paste/edit and upload flows can accidentally put
  prompt bodies, raw customer messages, tokens, or provider payloads into
  LiveView assigns or HTML. Mitigate by treating input as unsafe, bounding
  sizes, clearing raw values on unsafe failure, and rendering only safe
  validation projections.
- **Activation confusion**: Operators may assume activation switches live chat
  to persisted workflow runtime. Mitigate with clear UI labels and audit
  metadata: activation updates assignments only; Phase 67 owns live runtime
  migration.
- **Organization audit shape**: Existing `audit_events` has `tenant_id` but no
  organization ID column. Mitigate by recording organization action details in
  safe metadata and `target_type`/`target_id` for Phase 64. Plan a separate
  audit schema change only if filtering requirements demand it.
- **Diff leakage**: Raw JSON diffs can expose fields that should stay hidden.
  Mitigate by diffing safe projections instead of raw artifacts.
- **Dependency creep**: Adding Mermaid rendering now would expand asset, CSP,
  accessibility, and browser-QA work. Mitigate by using structured preview in
  Phase 64 and deferring graphical rendering.
- **LiveView module size**: Builder flows can become large. Mitigate with
  small context functions, projection/diff modules, and function components
  rather than placing parsing, validation, projection, diffing, and rendering
  all in one LiveView.
- **N+1 and slow admin pages**: Version lists, assignments, and projections
  can grow. Mitigate with bounded list limits, explicit preloads, stable
  ordering, and future pagination if needed.
- **Invalid snapshot semantics**: Persisted invalid review snapshots are useful
  but can confuse activation. Mitigate by requiring explicit operator choice
  and hard-disabling activation for non-valid versions.
- **Test fixture drift**: Canonical `planned_tool_answer` fixtures may change
  as later phases evolve. Mitigate by using fixture helpers and stable
  projection assertions rather than brittle full-map comparisons where exact
  ordering is not contractually important.

## Rollback Plan

- If Sprint 1 causes route or navigation issues, remove the new LiveView
  routes and builder navigation links. No data rollback is needed.
- If Sprint 2 validation preview or snapshot creation misbehaves, disable the
  submit actions and keep read-only workflow listing until the validation path
  is fixed.
- If Sprint 3 preview rendering leaks unsafe metadata, remove the affected
  panels and leave only safe workflow/version status until projections are
  corrected.
- If Sprint 4 diffing leaks unsafe fields or gives misleading results, disable
  diff controls and keep version list plus validation summaries.
- If Sprint 5 activation or rollback has defects, remove the UI actions while
  preserving backend assignment APIs and existing persisted versions. Existing
  assignments can be corrected through the already-tested context API or a
  controlled console task by an operator with production approval.
- Because Phase 64 should avoid migrations by default, code rollback should be
  sufficient unless implementation intentionally adds a schema change.

## Completion Criteria

Phase 64 is complete only when:

- Tenant and organization workflow-builder routes exist and are authenticated.
- Owner-scoped workflow list, version list, active assignment summary, and
  empty states are implemented.
- Paste and upload validation flows work for Mermaid plus sidecar JSON.
- Safe validation preview, structured graph preview, policy preview, and tool
  grant preview are implemented.
- Safe version diff is implemented.
- Activation and rollback UI call existing assignment APIs and emit safe audit
  events.
- Focused context, LiveView, security, upload, diff, activation, rollback, and
  audit tests pass.
- Browser QA passes or a precise blocker is documented.
- Roadmap and agent context handoff docs are updated after implementation.
- Live chat still uses the current static `planned_tool_answer` runtime path.
