# Plan: Phase 51 Admin LLM Operations UX And Audit Alignment

**Generated**: 2026-06-07
**Estimated Complexity**: Critical / Security-Sensitive
**Status**: Complete

## Overview

Phase 51 aligns the complete Phoenix LiveView admin application with the
backend architecture delivered through Phase 50. The current admin exposes
valuable tenant, conversation, LLM attempt, prompt manifest, usage, catalog,
integration, and job data, but it grew incrementally and now presents dense
implementation-oriented tables and JSON blocks without a coherent operator
journey.

The target is a dense, responsive operations console serving three needs
through progressive disclosure:

- A technical owner can inspect exact safe runtime evidence, prompt structure,
  route selection, retries, token budgets, cost, and failure causes.
- A support or operations user can find a tenant or conversation, understand
  what failed, and see the recommended next action without reading raw maps.
- A business operator can understand health, quality, usage, and cost trends
  without entering low-level diagnostics.

The application will keep one authorization role, `owner`, during this
development stage. The information architecture will use a hybrid model: a
global operations area for cross-tenant health and analytics plus a persistent
tenant workspace for tenant-scoped workflows.

Every evidence surface will provide up to three levels:

1. **Summary**: outcome, impact, health, cost, and the most important facts.
2. **Diagnostics**: workflow timeline, retry/fallback path, failure diagnosis,
   token budget, and evidence relationships.
3. **Raw safe metadata**: allowlisted, sanitized structural projections with
   copy and export controls.

Phase 51 must not relax Phase 50 data-safety rules. Pretty XML and JSON are
formatted views of safe structural metadata only. The UI must never reconstruct
or expose raw prompts, raw provider request/response bodies, hidden reasoning,
credentials, authorization headers, raw customer messages, or permanent full
transcripts.

Because this phase changes admin authorization, tenant-scoped queries,
browser-visible audit evidence, sanitized export, and staging deployment,
execute exactly one Sprint per batch. Validate and commit each Sprint, then stop
for handoff.

## Accepted Product Decisions

- Redesign the whole admin shell and application, with the deepest work on the
  LLM operations journey.
- Support technical, support/operations, and business needs through progressive
  disclosure rather than separate role-specific products.
- Keep only the `owner` role for now.
- Use a hybrid global operations dashboard and persistent tenant workspace.
- Keep Summary, Diagnostics, and Raw safe metadata evidence levels.
- Pretty-print safe XML and JSON with consistent two-space indentation and
  stable ordering where the source contract permits it.
- Include navigation, copy, URL-driven filtering, and sanitized export.
- Do not add retry, replay, re-execution, prompt editing, or provider mutation
  actions to audit screens.
- Add deterministic failure diagnosis and a recommended next action.
- Add analytics needed for future operational growth, including backend read
  models or indexes where measured query plans require them.
- Support desktop, tablet, phone, and short-phone viewports.
- Keep admin copy English-only.
- Reorganize admin URLs and LiveView modules where it produces a clearer
  boundary. Preserve temporary redirects for old deep links.
- Finish with local QA, staging deployment, a real Rails storefront widget
  workflow, admin-side correlation, a focused quality-agent audit, fixes, and a
  final deployment.

## Success Criteria

- An owner can start at `/admin`, identify degraded tenants or workflows, enter
  a tenant workspace, find a conversation, inspect a turn and its attempts, and
  reach a safe evidence view without losing tenant context.
- Conversation, turn, attempt, analytics, and system lists use URL-authoritative
  filters and bounded pagination.
- Each failed or recovered workflow presents a deterministic diagnosis,
  evidence for that diagnosis, and a recommended next action.
- Prompt/context evidence shows phase, tier, owner, format, selected/omitted
  reason, source tokens, budget, hashes, schema/version, and safe metadata
  without claiming to show exact provider bodies.
- Safe JSON/XML structural projections are readable, consistently indented,
  keyboard accessible, copyable, and covered by secrecy tests.
- Sanitized diagnostic JSON and aggregate CSV exports are owner-only,
  tenant-scoped, allowlisted, bounded, audited, and free of prohibited data.
- Global and tenant analytics expose useful date-range trends for turns,
  attempts, success, recovered retries, route fallback, failures, latency,
  tokens, cost, and memory/runtime participation.
- Existing public widget, SSE, REST, postMessage, storage, token, and read-only
  e-commerce contracts remain unchanged.
- Every admin surface has explicit loading, empty, filtered-empty, degraded,
  forbidden, and error states where applicable.
- Local LiveView tests, `mix precommit`, responsive Playwright QA, staging
  deployment, real widget correlation, and the final quality audit pass.

## Non-Goals

- No React, Vite, Shadow DOM, new frontend runtime, or asset-pipeline rewrite.
- No new roles, permission matrix, invitations, teams, or tenant-specific
  operator memberships.
- No prompt/model response editing, retry, replay, re-execution, job
  cancellation, or provider mutation from audit pages.
- No raw prompt, transcript, provider body, reasoning, credential, or token
  viewer.
- No cart, checkout, order mutation, product mutation, or support handoff.
- No widget redesign or public widget contract change.
- No admin localization framework; admin remains English-only.
- No speculative event warehouse or external analytics vendor.

## Architecture References

Local references:

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/llm-provider-evaluation.md`
- `docs/deployment/staging-runbook.md`
- `docs/planner-execution-discipline.md`
- `docs/archive/phase-11-admin-operations-plan.md`
- `docs/archive/phase-18-usage-retention-observability-and-live-llm-readiness-plan.md`
- `docs/archive/phase-41-llm-attempt-io-audit-and-provider-debugging-plan.md`
- `docs/archive/phase-50-llm-prompt-runtime-architecture-plan.md`
- `lib/chatbot_hub_ve/admin_operations.ex`
- `lib/chatbot_hub_ve/admin_operations/llm_attempt_audit.ex`
- `lib/chatbot_hub_ve/admin_operations/workflow_state_audit.ex`
- `lib/chatbot_hub_ve_web/components/admin_components.ex`
- `lib/chatbot_hub_ve_web/live/admin/`
- `.qa/web/`

External docs consulted while drafting:

- Phoenix LiveView 1.1 official documentation via Context7: same-LiveView URL
  changes use patch navigation and `handle_params/3`; bounded streams can
  manage changing lists; `Phoenix.LiveView.JS` supports declarative show/hide,
  focus, class, attribute, push, navigation, and patch interactions.

## Target Information Architecture

Canonical global routes:

- `/admin` - Operations overview.
- `/admin/tenants` - Tenant directory.
- `/admin/analytics` - Cross-tenant usage, quality, latency, and cost.
- `/admin/economics` - Pricing scenarios and economics.
- `/admin/runtime/models` - OpenRouter model admission and ordering.
- `/admin/system/jobs` - Oban queue and failure health.

Canonical tenant routes:

- `/admin/tenants/:tenant_id` - Tenant overview.
- `/admin/tenants/:tenant_id/conversations` - Conversation explorer.
- `/admin/tenants/:tenant_id/conversations/:session_id` - Session workspace.
- `/admin/tenants/:tenant_id/turns/:turn_id` - Turn workspace.
- `/admin/tenants/:tenant_id/attempts/:attempt_id` - Attempt inspector.
- `/admin/tenants/:tenant_id/llm-operations` - Tenant LLM health and analytics.
- `/admin/tenants/:tenant_id/knowledge/catalog` - Catalog.
- `/admin/tenants/:tenant_id/knowledge/catalog/:product_id` - Product detail.
- `/admin/tenants/:tenant_id/knowledge/rag` - RAG/index health.
- `/admin/tenants/:tenant_id/integrations/connections` - Connections.
- `/admin/tenants/:tenant_id/integrations/sync-runs` - Sync activity.
- `/admin/tenants/:tenant_id/settings` - Tenant, widget, assistant, and routing
  settings.
- `/admin/tenants/:tenant_id/settings/api-keys` - Token lifecycle.

Old admin URLs will temporarily redirect to canonical equivalents. Redirects
must preserve tenant/resource identifiers but must not copy arbitrary query
parameters without allowlisting them.

## UX And Visual Direction

- Direction: dense admin plus technical developer console.
- Use a restrained neutral foundation with semantic success, warning, danger,
  information, cost, and evidence accents. Avoid a one-hue dashboard.
- Keep page sections unframed. Use cards only for repeated records, compact
  metrics, modals, and genuinely bounded tools.
- Use persistent global navigation and a tenant workspace navigation bar or
  drawer. Preserve the selected tenant across tenant routes.
- Use existing icons for navigation and commands. Copy, export, filter, close,
  expand, and back controls use familiar icons with accessible names.
- Use tables on wide screens when comparison is the primary task. On narrow
  screens, render priority fields as labeled rows or compact record items.
- Keep Summary visible by default. Diagnostics and Raw safe metadata use
  accessible tabs/disclosures and may be deep-linked by an allowlisted param.
- Use stable responsive constraints, visible focus states, adequate touch
  targets, semantic headings, and practical WCAG 2.2 AA behavior.

## Backend And Presentation Boundaries

Split the broad `AdminOperations` module around concrete responsibilities while
keeping contexts responsible for tenant scope and authorization:

- `AdminOperations.OperationsOverview`
- `AdminOperations.TenantWorkspace`
- `AdminOperations.ConversationExplorer`
- `AdminOperations.FailureDiagnosis`
- `AdminOperations.PromptEvidence`
- `AdminOperations.UsageAnalytics`
- `AdminOperations.SanitizedExport`
- `AdminOperations.Filters`

These are target boundaries, not permission to create empty abstractions.
Extract a module only when its Sprint gives it a concrete query, mapping, or
policy responsibility.

LiveViews consume stable presentation structs/maps rather than interpreting raw
persistence maps repeatedly. Presentation contracts include explicit states and
labels, but business authorization and tenant scope remain server-side.

## Data Safety Contract

Allowed browser-visible evidence:

- Public IDs and safe timestamps.
- Phase, workflow step, route, model/provider slug, execution mode,
  retry/fallback counters, outcome, latency, normalized usage, and cost.
- Prompt layer IDs, versions, roles, tiers, formats, priorities, token
  estimates/caps, hashes, source references, and selected/omitted reasons.
- Sanitized structured-output projections already approved by the audit layer.
- Deterministic diagnosis category, rule version, evidence references, and
  recommended next action.

Prohibited browser-visible or exported evidence:

- Raw system/user/assistant prompts or reconstructed prompt text.
- Raw provider request/response/error bodies.
- Hidden reasoning or chain-of-thought.
- Unredacted customer messages or permanent full transcripts.
- Provider keys, widget/integration/admin/session tokens, authorization headers,
  credentials, or raw token digests.
- Arbitrary nested metadata that has not passed an allowlist and recursive
  sanitizer.

The Raw safe metadata label must always include `safe`. UI copy must not use
"exact body" or similar wording for structural projections.

## URL, Pagination, Export, Diagnosis, And Analytics Contracts

- Use `handle_params/3` as the authoritative parser for filters, sorting,
  evidence level, date range, and pagination state.
- Use patch navigation for same-LiveView changes and navigation for route
  changes.
- Reject/normalize unknown enums, malformed dates, out-of-range page sizes, and
  unauthorized resource identifiers.
- Default to 25 records and cap at 100. Prefer cursor pagination for growing
  attempt/event/usage lists.
- Reset streams when authoritative filters change; do not use unbounded
  infinite scrolling.
- Preserve list state through an allowlisted internal `return_to` contract.

Export contract:

- Versioned diagnostic JSON for one tenant-scoped session, turn, or attempt.
- CSV for the current aggregate/filter result set.
- Server-generated, owner-only, tenant-scoped, field-allowlisted, recursively
  sanitized, size/row bounded, audited, and not persisted by default.
- Safe public IDs and UTC timestamps in filenames.
- Safe content type, disposition, cache, and anti-sniffing headers.
- No transcript text, prompt content, provider bodies, secrets, reasoning, or
  unrestricted metadata.

Initial deterministic diagnosis categories:

- `authorization_or_configuration`
- `provider_rate_limit`
- `provider_timeout`
- `provider_transport`
- `structured_contract`
- `grounding_validation`
- `route_exhausted`
- `tool_or_live_fact`
- `memory_or_context`
- `cancelled_or_superseded`
- `unknown`

Each diagnosis includes category, label, severity, recovery state, rule
version, safe evidence references, and recommended next action. It is advisory
and never executes a retry or configuration change.

Analytics dimensions:

- Tenant, workflow phase, execution mode, provider/model/route position,
  outcome/recovery, diagnosis category, and memory/runtime participation where
  attribution is reliable.

Analytics measures:

- Turns, attempts, first-pass success, recovered retries, ordered-route
  fallback, terminal failure, tokens, cost, wall/provider p50/p95, prompt budget
  utilization, structured-contract failures, and grounding failures.
- Missing historical attribution is labeled partial; it is never fabricated.

## Prerequisites

- Read `docs/planner-execution-discipline.md` before every execution batch.
- Execute exactly one Sprint per batch and one commit per Sprint.
- Keep the public widget and read-only e-commerce contracts unchanged.
- Keep all tenant reads scoped inside contexts/read modules.
- Keep prohibited evidence out of assigns, HTML, events, logs, telemetry,
  errors, Playwright artifacts, and exports.
- Use existing LiveView, HEEx, Tailwind v4, DaisyUI/vendor assets, `app.js`, and
  `app.css`.
- Use existing `.qa/web` Playwright infrastructure.
- Local validation precedes staging deployment.

## Sprint 1: Admin Contract Baseline And Characterization

**Goal**: Freeze current routes, data exposure, authorization, and browser
journeys before changing architecture.

**Demo/Validation**:

- Every admin route maps to a user task, context query, mutation, tenant
  boundary, evidence level, and Phase 51 destination.
- Characterization tests cover login, dashboard, tenant, conversation, turn,
  attempt, settings, models, economics, and jobs.
- Responsive baseline runs without provider calls or secrets.

### Task 1.1: Record The Admin Surface Inventory

- **Location**: `docs/architecture.md`, `docs/security.md`, this plan
- **Description**: Inventory routes, LiveViews, context calls, mutations,
  limits, role branches, unsafe/misleading labels, and canonical destinations.
- **Dependencies**: None
- **Acceptance Criteria**:
  - Every route is global or tenant-scoped.
  - Owner/admin/viewer branches are enumerated.
  - Fields are classified as Summary, Diagnostics, Raw safe metadata,
    prohibited, or obsolete.
- **Validation**: Proofread against `router.ex` and the LiveView tree.

### Task 1.2: Add Authorization And Scope Characterization

- **Location**:
  - `test/chatbot_hub_ve_web/admin_auth_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Cover authenticated route behavior, tenant-not-found, and
  cross-tenant resource rejection.
- **Dependencies**: Task 1.1
- **Acceptance Criteria**:
  - Unauthenticated redirect and authenticated access are covered.
  - Session, turn, and attempt IDs cannot cross tenant scope.
  - Current non-owner access is documented as a baseline removed in Sprint 2.
- **Validation**: Focused admin auth and LiveView tests.

### Task 1.3: Add Compact Browser Baseline

- **Location**:
  - `.qa/web/tests/admin-phase-51-baseline.spec.mjs`
  - `.qa/web/playwright.config.ts`
- **Description**: Add deterministic owner login/navigation checks for
  landmarks, headings, overflow, console errors, and failed requests.
- **Dependencies**: Task 1.2
- **Acceptance Criteria**:
  - Uses synthetic/local fixtures and prints no credentials/customer data.
  - Output remains dot plus compact JSON.
  - Screenshots/traces remain failure-only.
- **Validation**: Desktop, tablet, phone, and short-phone run.

## Sprint 2: Owner-Only Authorization And Role Consolidation

**Goal**: Make owner-only access a server-enforced invariant before the new
operations console.

**Demo/Validation**:

- Only active owners can authenticate into or mount admin routes.
- Deprecated admin/viewer branches, copy, fixtures, and mutation checks are
  removed.
- Development users are deliberately consolidated.

### Task 2.1: Add Owner-Only HTTP And LiveView Policy

- **Location**:
  - `lib/chatbot_hub_ve_web/admin_auth.ex`
  - `lib/chatbot_hub_ve_web/router.ex`
  - `test/chatbot_hub_ve_web/admin_auth_test.exs`
- **Description**: Require an active owner in the browser pipeline and
  LiveView `on_mount`, with generic denial that discloses no account state.
- **Dependencies**: Sprint 1
- **Acceptance Criteria**:
  - Direct HTTP and connected LiveView access enforce the same rule.
  - Stale non-owner/inactive sessions are denied.
  - Context tenant scope remains mandatory.
- **Validation**: Plug, session controller, and LiveView auth tests.

### Task 2.2: Consolidate Account Role Data

- **Location**:
  - `lib/chatbot_hub_ve/accounts/user.ex`
  - `lib/chatbot_hub_ve/accounts.ex`
  - `lib/mix/tasks/accounts.create_operator.ex`
  - `priv/repo/migrations/*_consolidate_accounts_users_to_owner.exs`
  - related tests/fixtures
- **Description**: Migrate development admin/viewer users to owner and change
  defaults, validation, constraints, fixtures, and task inputs to owner-only.
- **Dependencies**: Task 2.1
- **Acceptance Criteria**:
  - Preflight records counts without emails.
  - Database/changeset reject future non-owner roles.
  - Rollback restores the broader constraint but documents that old role values
    cannot be reconstructed.
- **Validation**: Migration review/up/down plus focused account tests.

### Task 2.3: Remove Deprecated Role Branches

- **Location**: `lib/chatbot_hub_ve_web/live/admin/`, components, related tests
- **Description**: Remove viewer warnings and owner/admin mutation branching
  while preserving resource-specific token and audit rules.
- **Dependencies**: Task 2.2
- **Acceptance Criteria**:
  - No visible admin/viewer role copy remains.
  - No mutation loses tenant scope or audit events.
  - Token raw-value display remains one-time only.
- **Validation**: Role search plus focused LiveView tests.

## Sprint 3: Read Models, Filters, And Query Baseline

**Goal**: Establish stable, tenant-safe presentation contracts and measurable
query behavior before rebuilding screens.

### Task 3.1: Add Filter And Pagination Contracts

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/filters.ex`
  - `test/chatbot_hub_ve/admin_operations/filters_test.exs`
- **Description**: Parse date, outcome, phase, route, model, diagnosis, sorting,
  cursor/page, page size, and evidence level from allowlisted params.
- **Dependencies**: Sprint 2
- **Acceptance Criteria**:
  - Invalid values normalize or return field errors.
  - Page size is bounded.
  - Query state contains no tenant-external redirect.
- **Validation**: Unit tests including adversarial params.

### Task 3.2: Extract Stable Admin Read Models

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve/admin_operations/{operations_overview,tenant_workspace,conversation_explorer}.ex`
  - related tests
- **Description**: Extract concrete query/presentation boundaries while
  preserving temporary context delegates.
- **Dependencies**: Task 3.1
- **Acceptance Criteria**:
  - Tenant functions require `Tenants.Scope`.
  - Read models expose named fields and missing-data states.
  - No raw content enters LiveView assigns.
- **Validation**: Scoping, empty, ordering, and limit tests.

### Task 3.3: Measure And Index High-Growth Queries

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/`
  - optional `priv/repo/migrations/*_index_phase_51_admin_queries.exs`
  - `docs/architecture.md`
- **Description**: Review plans for conversations, turns, attempts,
  provider-path events, workflow steps, usage, and export candidates.
- **Dependencies**: Task 3.2
- **Acceptance Criteria**:
  - Tenant-leading predicates are used where scoped.
  - Indexes are added only when explain output justifies them.
  - Migration locking/rollback is documented.
- **Validation**: Local `EXPLAIN` and context tests.

**Demo/Validation**:

- Filter parsing, bounded pagination, stable read models, and measured query
  plans are available without changing visible behavior.

## Sprint 4: Design Foundation And Responsive Shell

**Goal**: Introduce reusable visual, navigation, responsive, and state
primitives for the redesigned application.

### Task 4.1: Define Admin Tokens And Layout Constraints

- **Location**:
  - `assets/css/app.css`
  - `lib/chatbot_hub_ve_web/components/layouts.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
- **Description**: Define semantic colors, density, spacing, borders, focus,
  tables, code viewers, and responsive layout rules with current tooling.
- **Dependencies**: Sprint 3
- **Acceptance Criteria**:
  - No `@apply`, inline scripts, new bundles, or frontend runtime.
  - Status does not depend on color alone.
  - Long IDs/models/hashes stay inside bounded regions.
- **Validation**: Asset build and component tests.

### Task 4.2: Build The Global Admin Shell

- **Location**: layouts, root layout, layout tests
- **Description**: Add semantic global navigation, current-section state,
  responsive menu/drawer, breadcrumbs, and owner session controls.
- **Dependencies**: Task 4.1
- **Acceptance Criteria**:
  - Desktop/mobile expose the same destinations.
  - Menu focus/keyboard behavior is accessible.
  - No token/sensitive assign appears in navigation markup.
- **Validation**: Component tests and responsive shell smoke.

### Task 4.3: Add Operations Components

- **Location**: admin components and component tests
- **Description**: Add page header, metric, status, filter, pagination, record
  list, timeline, evidence-level, diagnosis, recommendation, empty/degraded,
  and safe code-viewer primitives.
- **Dependencies**: Task 4.2
- **Acceptance Criteria**:
  - Components accept presentation data, not raw schemas.
  - Icon-only actions have accessible names/tooltips.
  - No nested cards or layout-shifting controls.
- **Validation**: State, semantic, and long-content tests.

**Demo/Validation**:

- The shell and reusable components work across all four target viewports with
  loading, empty, warning, failure, and evidence states.

## Sprint 5: Canonical Routes And Tenant Workspace

**Goal**: Implement the hybrid global/tenant navigation model without breaking
existing deep links.

### Task 5.1: Add Canonical Routes

- **Location**: `router.ex`, reorganized admin LiveViews, router tests
- **Description**: Introduce the target route map and reorganize modules
  incrementally.
- **Dependencies**: Sprint 4
- **Acceptance Criteria**:
  - Verified routes compile.
  - Global/tenant route groups are distinct.
  - Tenant routes load through scoped contexts.
- **Validation**: Route and mount tests for every canonical route.

### Task 5.2: Add Allowlisted Legacy Redirects

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/admin/legacy_route_controller.ex`
  - `router.ex`
  - controller tests
- **Description**: Redirect old activity, session, turn, attempt, catalog, RAG,
  connection, sync, model, and jobs URLs.
- **Dependencies**: Task 5.1
- **Acceptance Criteria**:
  - IDs are preserved and re-resolved at scoped destinations.
  - Only recognized filters are forwarded.
  - External/protocol-relative redirect values are rejected.
- **Validation**: Redirect and open-redirect tests.

### Task 5.3: Build Tenant Workspace Navigation

- **Location**: admin components and `live/admin/tenant_workspace/`
- **Description**: Add persistent tenant identity/status, health indicators,
  section navigation, and compact mobile selector.
- **Dependencies**: Task 5.2
- **Acceptance Criteria**:
  - Current tenant/section are clear at all viewports.
  - Public ID is copyable without credentials.
  - Section navigation cannot silently switch tenant.
- **Validation**: LiveView tests and responsive QA.

**Demo/Validation**:

- Owners navigate Overview, Conversations, LLM Operations, Knowledge,
  Integrations, and Settings while retaining tenant context; old URLs redirect.

## Sprint 6: Global Operations Overview

**Goal**: Replace the basic dashboard with a cross-tenant health and
investigation overview.

### Task 6.1: Add Operations Overview Read Model

- **Location**: operations overview module/tests
- **Description**: Aggregate bounded health, recent failures/recoveries,
  usage/cost, queue state, and affected tenants.
- **Dependencies**: Sprint 5
- **Acceptance Criteria**:
  - Metrics define windows and partial coverage.
  - Links expose only approved IDs.
  - Empty/degraded dependencies are explicit.
- **Validation**: Healthy, degraded, empty, and mixed-tenant tests.

### Task 6.2: Build Operations LiveView

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/operations_live/index.ex`
  - related tests
- **Description**: Render priority alerts, compact metrics, trends, affected
  tenants, and investigation links.
- **Dependencies**: Task 6.1
- **Acceptance Criteria**:
  - First viewport communicates overall health/top issues.
  - Non-navigating metrics are not fake clickable cards.
  - Mobile prioritizes issues and tenants.
- **Validation**: LiveView tests and desktop/phone screenshots.

### Task 6.3: Add URL-Driven Dashboard Filters

- **Location**: operations LiveView/tests
- **Description**: Add date, health, recovery, and tenant filters through
  `handle_params/3` and patch navigation.
- **Dependencies**: Task 6.2
- **Acceptance Criteria**:
  - Refresh/back/forward preserve state.
  - Invalid filters normalize safely.
  - Filtered-empty differs from no data.
- **Validation**: Parameter/history tests.

**Demo/Validation**:

- `/admin` shows current operational health and shareable filtered
  investigation entry points.

## Sprint 7: Tenant Overview And Conversation Explorer

**Goal**: Make tenant context and conversation discovery fast, filterable, and
responsive.

### Task 7.1: Build Tenant Overview

- **Location**:
  - tenant workspace read model
  - `live/admin/tenant_workspace/overview_live.ex`
  - related tests
- **Description**: Replace the mixed tenant page with configuration, knowledge,
  integration, widget, LLM, usage, and recent-issue health/navigation.
- **Dependencies**: Sprint 6
- **Acceptance Criteria**:
  - Overview links to every workspace section.
  - Unknown differs from healthy.
  - Editable configuration moves to Settings.
- **Validation**: Context and LiveView tests.

### Task 7.2: Add Filterable Conversation Query

- **Location**: conversation explorer module/tests
- **Description**: Add scoped, bounded rows and filters for safe ID, date,
  status, failure/recovery, model/route, and supported cost/token ranges.
- **Dependencies**: Task 7.1
- **Acceptance Criteria**:
  - Requires tenant scope.
  - Searches only safe/indexed fields.
  - Rows expose outcome, recovery, attempts, latency, tokens/cost, and activity
    without raw messages.
- **Validation**: Scope, pagination, filter, and query-count tests.

### Task 7.3: Build Conversation Explorer

- **Location**:
  - `live/admin/conversations_live/index.ex`
  - related tests
- **Description**: Build URL-filtered desktop comparison table and mobile
  priority-record layout.
- **Dependencies**: Task 7.2
- **Acceptance Criteria**:
  - Back from detail preserves list state.
  - No page-level horizontal scrolling.
  - Filtered-empty state is actionable.
- **Validation**: LiveView and responsive Playwright tests.

**Demo/Validation**:

- Owners can understand tenant health and locate relevant conversations from
  desktop, tablet, or phone.

## Sprint 8: Deterministic Failure Diagnosis

**Goal**: Convert safe runtime failures into consistent operator language and
recommended investigation steps.

### Task 8.1: Define Versioned Diagnosis Rules

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/failure_diagnosis.ex`
  - related tests
  - `docs/llm-provider-evaluation.md`
- **Description**: Implement ordered rules over existing safe failure, route,
  retry, validator, workflow-step, and provider metadata.
- **Dependencies**: Sprint 7
- **Acceptance Criteria**:
  - Rule precedence is explicit/versioned.
  - Every category has recovery-aware copy and next action.
  - Evidence references name safe fields/attempts without copying values.
- **Validation**: Table-driven tests across all categories/ambiguities.

### Task 8.2: Integrate Diagnosis Into Read Models

- **Location**: overview, explorer, attempt audit, related tests
- **Description**: Add consistent diagnosis to global, tenant, session, turn,
  and attempt presentations without initially persisting derived labels.
- **Dependencies**: Task 8.1
- **Acceptance Criteria**:
  - Same evidence yields same category across screens.
  - Recovered failures are not terminal incidents.
  - Missing evidence does not crash pages.
- **Validation**: Cross-model consistency tests.

### Task 8.3: Add Diagnosis UI

- **Location**: admin components/tests
- **Description**: Render severity, recovery, evidence summary, and next action.
- **Dependencies**: Task 8.2
- **Acceptance Criteria**:
  - Recommendation is advisory with no execution control.
  - Unknown state is useful/non-alarming.
  - Component remains compact on phone.
- **Validation**: State, keyboard, and responsive tests.

**Demo/Validation**:

- Failed and recovered workflows show deterministic, explainable diagnoses;
  insufficient evidence produces an honest unknown.

## Sprint 9: Session And Turn Operations Workspace

**Goal**: Replace dense session/turn pages with a coherent investigation path.

### Task 9.1: Build Session Workspace

- **Location**:
  - `live/admin/conversations_live/show.ex`
  - conversation explorer/read model
  - related tests
- **Description**: Recompose session audit into overview, turns, bounded
  redacted context, memory/runtime summary, and safe metadata levels.
- **Dependencies**: Sprint 8
- **Acceptance Criteria**:
  - Full transcripts are not loaded/exported.
  - Redaction/retention limits are visible.
  - Turn navigation preserves return state.
- **Validation**: Secrecy, retention, and navigation tests.

### Task 9.2: Add Turn Workspace Read Model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
  - workflow-state audit
  - related tests
- **Description**: Normalize steps, attempts, retry/fallback edges,
  tokens/cost, manifests, structured outputs, and diagnosis.
- **Dependencies**: Task 9.1
- **Acceptance Criteria**:
  - Timeline order is deterministic.
  - Wall/provider time remain distinct.
  - Strict-schema/tool-call modes remain distinct.
- **Validation**: Success, retry, fallback, failure, missing-step, and memory
  fixtures.

### Task 9.3: Build Turn Workspace

- **Location**: `live/admin/turns_live/show.ex`, related tests
- **Description**: Render Summary, Diagnostics, and Raw safe metadata with a
  mobile-safe workflow timeline.
- **Dependencies**: Task 9.2
- **Acceptance Criteria**:
  - Default explains what happened before low-level metadata.
  - Retry/fallback does not imply a hard-coded final answer.
  - Evidence level is deep-linkable/allowlisted.
- **Validation**: LiveView and responsive journey tests.

### Task 9.4: Remove Superseded Session/Turn Render Paths

- **Location**: old chat session/turn LiveViews and tests
- **Description**: Remove duplicate helpers after routes/redirects are proven.
- **Dependencies**: Task 9.3
- **Acceptance Criteria**:
  - No duplicate labels/stale routes.
  - Deep-link redirects pass.
  - Module-size gates improve or remain valid.
- **Validation**: Tests and dead-reference search.

**Demo/Validation**:

- Owners move from session context to a clear turn timeline and linked attempts
  without losing tenant/list context.

## Sprint 10: LLM Attempt Inspector

**Goal**: Align attempt UI language/evidence with the Phase 50 runtime and safe
structural audit contract.

### Task 10.1: Refine Attempt Audit Read Model

- **Location**: LLM attempt audit module/tests
- **Description**: Produce explicit summary, diagnostics, provider path, safe
  structural I/O, prompt references, and raw-safe sections.
- **Dependencies**: Sprint 9
- **Acceptance Criteria**:
  - Legacy missing fields have unavailable states.
  - Structural projections are not called provider bodies.
  - Retry/route index, mode, healing, and usage are clear.
- **Validation**: Success, HTTP/transport error, contract retry, fallback, and
  tool-call fixtures.

### Task 10.2: Build Canonical Attempt Inspector

- **Location**: `live/admin/attempts_live/show.ex`, related tests
- **Description**: Build the three-level experience and provider-path timeline.
- **Dependencies**: Task 10.1
- **Acceptance Criteria**:
  - Labels use `Safe request structure`, `Safe response structure`, and
    `Raw safe metadata`.
  - All resource links remain tenant-scoped.
  - Phone prioritizes outcome, diagnosis, route, and timing.
- **Validation**: LiveView and Playwright inspection tests.

### Task 10.3: Retire Superseded Attempt Page

- **Location**: old attempt LiveView and browser test
- **Description**: Move tests to canonical route and remove obsolete helpers.
- **Dependencies**: Task 10.2
- **Acceptance Criteria**:
  - Old links redirect.
  - Misleading body copy is gone.
  - Browser QA asserts prohibited headings are absent.
- **Validation**: Route, LiveView, and browser tests.

**Demo/Validation**:

- An owner can understand phase, mode, route, retry scope, contract, timings,
  usage/cost, outcome, diagnosis, and evidence without raw provider data.

## Sprint 11: Prompt Evidence And Safe Formatters

**Goal**: Make prompt architecture, token budgets, and formats readable without
exposing prompt content.

### Task 11.1: Add Safe Evidence Formatter

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/safe_evidence_formatter.ex`
  - related tests
- **Description**: Format sanitized allowlisted structures as deterministic
  JSON/XML with two-space indentation; normalize safe text/Markdown.
- **Dependencies**: Sprint 10
- **Acceptance Criteria**:
  - XML is generated only from safe structures, escapes content, and never
    parses raw prompt strings.
  - Oversized/unsupported values become safe unavailable/truncated results.
  - Recursive secrecy fixtures pass before formatting.
- **Validation**: Escaping, nesting, ordering, limits, and prohibited-data tests.

### Task 11.2: Add Prompt Evidence Read Model

- **Location**: prompt evidence module/tests
- **Description**: Convert Phase 50 manifests into Summary, Diagnostics, Raw
  safe metadata, and budget utilization.
- **Dependencies**: Task 11.1
- **Acceptance Criteria**:
  - Selected/omitted layers are explained without content reconstruction.
  - Source totals reconcile or show mismatch.
  - Format labels come from registry metadata, not guessing.
- **Validation**: Planner, final, tool, and AgentMemory fixtures.

### Task 11.3: Build Prompt Evidence Components And Copy Hook

- **Location**: admin components, existing JS hook area, related tests
- **Description**: Replace the monolithic panel with layer summary, budget
  visualization, disclosure, format viewer, and copy controls.
- **Dependencies**: Task 11.2
- **Acceptance Criteria**:
  - Clipboard copies exactly visible safe representation.
  - Success/failure is announced without logging content.
  - Code regions are bounded and mobile-safe.
- **Validation**: Component, hook, clipboard, keyboard, responsive tests.

### Task 11.4: Integrate Across Turn And Attempt Views

- **Location**: canonical turn/attempt LiveViews
- **Description**: Use one evidence contract and remove duplicated
  interpretation.
- **Dependencies**: Task 11.3
- **Acceptance Criteria**:
  - Same manifest has identical labels/totals.
  - DOM/copy IDs remain unique.
  - No raw content enters assigns.
- **Validation**: Cross-page consistency/secrecy tests.

**Demo/Validation**:

- Prompt layers, formats, hashes, source tokens, and budgets are inspectable as
  readable safe JSON/XML/text/Markdown metadata.

## Sprint 12: Global And Tenant LLM Analytics

**Goal**: Add bounded analytics for quality, reliability, tokens, cost, latency,
and runtime behavior.

### Task 12.1: Define Measures And Coverage

- **Location**:
  - architecture/evaluation docs
  - usage analytics module
- **Description**: Define formulas, source tables, windows, recovery/cost/time
  semantics, and earliest reliable dates.
- **Dependencies**: Sprint 11
- **Acceptance Criteria**:
  - First-pass and recovered success differ.
  - Wall/provider time differ.
  - Missing memory/budget attribution is labeled partial.
- **Validation**: Formula review against runtime data.

### Task 12.2: Implement Bounded Aggregates

- **Location**:
  - usage analytics module/tests
  - usage/provider path modules
  - optional measured index migration
- **Description**: Add global/tenant aggregates for accepted dimensions and
  measures.
- **Dependencies**: Task 12.1
- **Acceptance Criteria**:
  - Date ranges/scans are bounded.
  - Tenant analytics require scope.
  - Money uses Decimal, never float.
  - Mixed tenants/retries/fallback/missing data are tested.
- **Validation**: Context tests and query-plan review.

### Task 12.3: Build Global Analytics

- **Location**: `live/admin/analytics_live/index.ex`, related tests
- **Description**: Render trend summaries/distributions/comparisons with date,
  tenant, phase, model, route, outcome, and diagnosis filters.
- **Dependencies**: Task 12.2
- **Acceptance Criteria**:
  - Accessible tables/summary are the baseline; charts are optional.
  - Metrics show unit, window, and denominator.
  - Filters work on phone.
- **Validation**: LiveView history and responsive tests.

### Task 12.4: Build Tenant LLM Operations

- **Location**:
  - `live/admin/tenant_workspace/llm_operations_live.ex`
  - related tests
- **Description**: Reuse analytics for scoped reliability, cost/tokens, routes,
  models, phases, diagnoses, and recent issues.
- **Dependencies**: Task 12.3
- **Acceptance Criteria**:
  - Query params cannot override tenant scope.
  - Issues link to canonical investigation.
  - Empty tenant shows useful coverage guidance.
- **Validation**: Isolation and LiveView tests.

**Demo/Validation**:

- Global and tenant analytics provide shareable, bounded, coverage-aware views.

## Sprint 13: Export, Comparison, And Investigation Ergonomics

**Goal**: Complete copy, export, filtering, comparison, and navigation tools
without runtime mutations.

### Task 13.1: Add Sanitized Export Builders

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/sanitized_export.ex`
  - related tests
- **Description**: Define versioned allowlists for session/turn/attempt JSON and
  aggregate analytics CSV.
- **Dependencies**: Sprint 12
- **Acceptance Criteria**:
  - Tenant scoped and recursively sanitized.
  - Row/nesting/byte/date caps enforced.
  - Prohibited keys/value patterns fail closed.
  - CSV formula injection is escaped.
- **Validation**: Security fixtures and cross-tenant tests.

### Task 13.2: Add Owner-Only Export Endpoints

- **Location**:
  - `controllers/admin/export_controller.ex`
  - router, admin audit, controller tests
- **Description**: Return downloads with safe headers and content-free audit
  events containing kind, scope, filters hash, row count, and result.
- **Dependencies**: Task 13.1
- **Acceptance Criteria**:
  - Unauthorized/cross-tenant requests fail safely.
  - Responses disable cache/sniffing.
  - Logs/audit never contain export content.
- **Validation**: Auth, headers, audit, and secrecy tests.

### Task 13.3: Add Safe Comparison And Return State

- **Location**: turn/attempt LiveViews, components, tests
- **Description**: Compare allowlisted attempt/turn fields and preserve
  explorer/session/turn/attempt navigation state.
- **Dependencies**: Task 13.2
- **Acceptance Criteria**:
  - Compare route/model/outcome/time/token/cost/diagnosis, not raw maps.
  - Return targets are internal/allowlisted.
  - Selection is bounded/mobile-safe.
- **Validation**: Comparison/navigation/open-redirect tests.

### Task 13.4: Add Copy/Export Browser QA

- **Location**: `.qa/web/tests/admin-evidence-tools.spec.mjs`
- **Description**: Test clipboard, downloads, filenames, forbidden strings, and
  keyboard behavior.
- **Dependencies**: Task 13.3
- **Acceptance Criteria**:
  - Sensitive fixture output is not retained.
  - Temporary downloads are deleted.
  - No raw prompt/body labels or token patterns appear.
- **Validation**: Desktop and phone Playwright run.

**Demo/Validation**:

- Owners can safely copy/compare/export the approved evidence needed to
  investigate or share a diagnostic summary.

## Sprint 14: Remaining Admin Alignment And Local Quality Gate

**Goal**: Apply the new shell, hierarchy, states, responsiveness, and
accessibility to all remaining admin surfaces and run the complete local gate.

### Task 14.1: Split Tenant Settings From Overview

- **Location**:
  - `live/admin/tenant_workspace/settings_live.ex`
  - `live/admin/tenant_workspace/api_keys_live.ex`
  - related tests
- **Description**: Rehome tenant/origin/widget/assistant/routing/diagnostic/token
  forms under Settings with unchanged domain behavior.
- **Dependencies**: Sprint 13
- **Acceptance Criteria**:
  - Validation, audit, one-time token display, and routing constraints remain.
  - Long forms use semantic sections, not nested cards.
  - Mobile actions do not overlap fields.
- **Validation**: LiveView and browser form tests.

### Task 14.2: Align Knowledge And Integrations

- **Location**:
  - `live/admin/tenant_workspace/knowledge/`
  - `live/admin/tenant_workspace/integrations/`
  - related tests
- **Description**: Move Catalog, product, RAG, Connections, and Sync Runs to
  canonical routes with shared filters/states.
- **Dependencies**: Task 14.1
- **Acceptance Criteria**:
  - Read-only e-commerce contract remains.
  - Mutations remain owner-only, scoped, audited, and Oban-backed as required.
  - Tables adapt to narrow screens.
- **Validation**: Existing/focused tests and responsive QA.

### Task 14.3: Align Economics, Models, And Jobs

- **Location**:
  - economics LiveViews
  - `live/admin/runtime/`
  - `live/admin/system/`
  - related tests
- **Description**: Move global tools to canonical sections and apply shared
  shell, filters, states, and mobile patterns.
- **Dependencies**: Task 14.2
- **Acceptance Criteria**:
  - Model controls retain validation/audit.
  - Jobs remain read-only.
  - Economics Decimal semantics remain.
- **Validation**: Focused tests and responsive QA.

### Task 14.4: Run Accessibility, Responsive, Performance, And Secrecy Audit

- **Location**:
  - `.qa/web/tests/admin-phase-51-responsive.spec.mjs`
  - `.qa/web/tests/admin-phase-51-accessibility.spec.mjs`
- **Description**: Check landmarks, headings, labels, keyboard/focus,
  disclosures, menus, touch targets, reduced motion, overflow, console,
  requests, and safe exposure.
- **Dependencies**: Task 14.3
- **Acceptance Criteria**:
  - All four target viewports pass.
  - No page-level overflow/overlap.
  - No prohibited data in HTML, payloads, console, URLs, or artifacts.
- **Validation**: Compact Playwright suite.

### Task 14.5: Run Full Local Quality Gate

- **Location**: Repository-wide validation only
- **Description**: Run focused tests, assets, `mix precommit`, and admin browser
  suites.
- **Dependencies**: Task 14.4
- **Acceptance Criteria**:
  - Phase tests and `mix precommit` pass.
  - Browser output remains compact.
  - Pre-existing unrelated failures are documented, not hidden/weakened.
- **Validation**: Commands in Testing Strategy.

**Demo/Validation**:

- The entire admin uses one coherent responsive system and passes local native
  and browser gates.

## Sprint 15: Staging Correlation, Quality Audit, And Final Deployment

**Goal**: Prove the admin against a real storefront workflow, fix bounded
issues, run the quality agent, deploy the audited release, and close Phase 51.

### Task 15.1: Capture Staging And Rollback Baseline

- **Location**: staging runbook and this plan's closure section
- **Description**: Record Hub/Rails health, active release, tenant, owner login
  method, prerequisites, spend cap, and rollback without secrets.
- **Dependencies**: Sprint 14
- **Acceptance Criteria**:
  - Rails remains `http://82.39.186.26:34159` unless config changes.
  - Hub URL comes from staging config.
  - Credentials use environment variables only.
- **Validation**: Health/config preflight.

### Task 15.2: Deploy Candidate

- **Location**: deployment config/runbook only as needed
- **Description**: Deploy, apply reviewed migrations, verify health, owner
  login, routes, redirects, assets, and release version.
- **Dependencies**: Task 15.1
- **Acceptance Criteria**:
  - Release/rollback versions recorded.
  - Rails remains untouched unless evidence requires it.
  - Migrations and health are clean.
- **Validation**: Staging release smoke.

### Task 15.3: Run Real Widget And Admin Correlation

- **Location**:
  - `.qa/web/tests/widget-live-workflow.spec.ts`
  - `.qa/web/tests/admin-staging-correlation.spec.mjs`
- **Description**: Run one bounded widget workflow, hold safe correlation IDs
  in memory, then investigate it through global, tenant, conversation, turn,
  attempt, prompt evidence, analytics, and export views.
- **Dependencies**: Task 15.2
- **Acceptance Criteria**:
  - Widget contracts/response remain unchanged.
  - Retry CTA behavior remains correct.
  - Admin outcome, route/retry, usage, cost, diagnosis, and recommendation
    reconcile with safe facts.
  - No credentials/raw customer text/tokens enter artifacts.
- **Validation**: Compact staging report and safe correlation summary.

### Task 15.4: Apply Only Bounded Confirmed Fixes

- **Location**: Determined by evidence
- **Description**: Fix Phase 51 presentation, scoped query, label, state,
  accessibility, or small deployment issues.
- **Dependencies**: Task 15.3
- **Acceptance Criteria**:
  - Stop/replan for public contract change, runtime redesign, credential model
    change, destructive production migration, or new frontend runtime.
  - Every fix has a regression test.
- **Validation**: Focused checks, redeploy, rerun affected path.

### Task 15.5: Run Focused Quality-Agent Audit

- **Location**: Phase 51 changed files/contracts
- **Description**: Audit auth, tenant scope, secrecy, exports, diagnosis,
  queries, responsive UX, accessibility, routes, module size, and tests.
- **Dependencies**: Task 15.4
- **Acceptance Criteria**:
  - Findings include severity, evidence, disposition, validation.
  - Confirmed Phase 51 issues are fixed; unrelated cleanup is deferred.
  - No test/sanitizer/auth/quality gate is weakened.
- **Validation**: Focused tests, `mix precommit`, affected browser suites.

### Task 15.6: Deploy Audited Release And Close

- **Location**:
  - roadmap
  - staging runbook
  - this plan, then `docs/archive/`
- **Description**: Deploy audited commit, rerun real workflow/admin
  confirmation, record release/rollback/evidence, mark complete, and archive.
- **Dependencies**: Task 15.5
- **Acceptance Criteria**:
  - Final health/login/admin/widget correlation pass.
  - Roadmap/completion notes are current.
  - Residual risks/deferred work are explicit.
- **Validation**: Final staging smoke, compact browser report, link check.

**Demo/Validation**:

- The final staging release correlates one real Rails widget workflow through
  the redesigned admin and has a recorded rollback and audit disposition.

## Sprint 15 Closure

Phase 51 closed on June 7, 2026 after one candidate deployment, one bounded live
Rails widget workflow, a focused quality audit, and a final audited deployment.

### Staging Baseline And Candidate

- Rails remained healthy and unchanged at `http://82.39.186.26:34159`.
- Hub health, `/admin` login redirect, owner login, canonical routes, legacy
  redirects, and digested assets passed at `http://82.39.186.26:34160`.
- The pre-candidate active release was
  `29a4623664042bdd72243f51d98f1a41f1bc4f74`; the older Phase 50 rollback was
  `31566e3126a1791852f36216ee6e8e4c51e6e501`.
- The candidate image was
  `9f6144dd3ed8c0e583ef9352c3b7d81341464d1e_uncommitted_617df6b2b445b5ae`.
  It is the immediate rollback image for the final Phase 51 release.
- Direct port publishing required the documented staging maintenance sequence:
  `kamal app stop -d staging` followed by `kamal deploy -d staging`.
- Release migrations completed with all 66 migrations up. Owner consolidation
  reported zero legacy admin or viewer rows.
- The audited release is the clean Sprint 15 closure commit. Its exact commit
  hash is emitted by the final deployment and recorded in the handoff because a
  commit cannot contain its own hash.

### Real Workflow Correlation

- One synthetic catalog request was issued through the low-privilege Rails
  widget. The response was non-empty, rendered product cards, and never exposed
  a retry CTA.
- The workflow completed with four persisted attempts and reconciled through
  global overview, global analytics, tenant analytics, conversation, turn,
  attempt, prompt evidence, diagnosis, and sanitized exports.
- The browser reported zero admin errors, failed requests, or failed responses.
- JSON and CSV exports passed prohibited token, authorization, credential, raw
  prompt, provider body, and transcript checks.
- Final admin confirmation reused the existing safe public session identifier,
  so it issued no additional provider request.
- Credentials, raw widget tokens, generated public correlation identifiers,
  and real customer text were not committed to closure documentation or
  artifacts. The test contains only its reviewed synthetic catalog prompt.

### Audit Findings

- **Medium, fixed**: API-key rotation failures rendered `inspect(reason)` in a
  browser flash. The LiveView now returns a generic error, and a regression test
  forces an invalid persisted scope and proves changeset details stay hidden.
- **Low, fixed**: the staging correlation selected the first tenant card, which
  could be the hidden mobile representation on desktop. It now requires a
  visible tenant card and supports admin-only reuse of an existing session.
- **Low, fixed**: Dialyzer found an unreachable non-map fallback in the safe
  prompt-evidence accessor. The dead clause was removed.
- **Informational, disposed**: Sobelow reported Ecto query and `send_resp`
  findings. The query uses parameterized Ecto expressions; export content is
  generated by explicit allowlists, recursive prohibited-value checks, row and
  byte caps, safe filenames, attachment headers, and no-store headers. Exact
  function-level scanner exceptions document those reviewed boundaries.
- **Informational, deferred**: module-size warnings remain below the enforced
  failure threshold. The Phase 51 settings LiveView warning is 1,384 lines
  against a 2,100-line failure threshold; no closure refactor was justified.
- No critical or high-severity Phase 51 issue remained after validation.

### Final Validation

- Focused context, auth, controller, component, and LiveView suite:
  168 tests, 0 failures.
- `mix assets.build`: passed.
- `mix precommit`: passed with 934 tests, 0 failures.
- Phase 51 local browser harness: 14 passed, 2 expected skips.
- Staging non-provider widget smoke: 4 passed, 1 expected skip.
- The live widget phase completed; its first combined run exposed the hidden-card
  selector defect. The fixed admin-only correlation then passed against that
  same workflow without another provider request.
- `mix quality.agent`: all six checks passed, including dependency audit,
  Sobelow, Credo, Dialyzer, module-size enforcement, and Doctor.

### Residual Risks

- Staging still uses raw HTTP. Production-like TLS and proxy routing remain
  separate deployment work.
- Direct `34160:4000` publishing requires a short staging maintenance window for
  deploys.
- The immediate rollback image includes the validated Phase 51 candidate but
  predates the closure-only audit fixes. The older fully audited Phase 50
  release remains available if a deeper rollback is required.

## Sprint 16: Staging Database Reset And Production Seed Contract

**Goal**: Provide and execute a controlled staging database reset path that
drops stale conversation/dashboard state, recreates the database from
migrations, seeds only platform-level LLM model catalog data, and bootstraps an
owner login from runtime environment so the admin dashboard is immediately
usable without creating tenants or e-commerce records.

**Batch**: 16 of 16.

**Complexity**: High. This Sprint intentionally performs destructive database
work in staging and touches release/deployment operations, seed data, and LLM
route initialization. Tenant, widget, origin, and e-commerce setup are
intentionally left owner-managed after deploy.

### Task 16.1: Confirm Reset Preconditions

- **Location**: this plan, staging runbook, deployment commands
- **Description**: Re-open the archived plan, confirm the user explicitly
  approved a staging reset, verify the worktree is clean, and confirm the seed
  does not create tenant/store data before dropping the database.
- **Dependencies**: Sprint 15
- **Acceptance Criteria**:
  - Reset approval is recorded in this Sprint.
  - The reset is scoped to staging only.
  - Tenant/store setup is explicitly out of seed scope.
- **Validation**: Plan update and command preflight.

### Task 16.2: Define Model-Only Seed Contract And Owner Bootstrap Boundary

- **Location**:
  - `priv/repo/seeds.exs`
  - seed/release support modules
  - staging runbook
- **Description**: Define the platform LLM records the hub should have
  immediately after a reset, keep the seed idempotent for future staging
  rebuilds, and keep owner creation in a runtime bootstrap path instead of seed
  data.
- **Dependencies**: Task 16.1
- **Acceptance Criteria**:
  - Seed creates or updates only global OpenRouter model catalog rows.
  - Seed does not create owners, tenants, origins, widget settings, API keys, or
    e-commerce connections.
  - Owner bootstrap remains separate from seed data and runs from
    `ADMIN_EMAIL`/`ADMIN_PASSWORD` when release bootstrap/reset is executed.
  - Tenant/store setup remains an owner-managed post-deploy workflow.
  - Seed does not create conversations, chat labels, transcripts, usage rows, or
    audit clutter.
- **Validation**: Focused seed tests and database count checks.

### Task 16.3: Implement Release Reset, Bootstrap, And Seed Support

- **Location**:
  - `lib/chatbot_hub_ve/seeds.ex`
  - `lib/chatbot_hub_ve/release.ex`
  - `rel/overlays/bin/`
  - deployment/runbook docs
- **Description**: Add deployed-image commands for seed, bootstrap, and reset so
  production can run `migrate -> seed -> bootstrap owner` and staging can run
  `drop -> create -> migrate -> seed -> bootstrap owner` without ad hoc
  application code.
- **Dependencies**: Task 16.2
- **Acceptance Criteria**:
  - `mix run priv/repo/seeds.exs` delegates to the seed module.
  - Release `seed` runs migrations' resulting schema and writes only the seed
    model catalog baseline.
  - Release `bootstrap` migrates, seeds the global model catalog, and creates or
    updates the owner login from runtime environment.
  - Release `reset` drops, creates, migrates, seeds, and creates or updates the
    owner login from runtime environment.
  - Commands do not require or log raw credentials, provider keys, widget
    tokens, or e-commerce credentials.
- **Validation**: Focused tests, compile, and local seed dry run.

### Task 16.4: Validate Model Catalog Compatibility

- **Location**:
  - OpenRouter model catalog migrations
  - model-only seed
  - staging config
- **Description**: Ensure the seeded route IDs come from the migrated
  OpenRouter catalog and cover current staging models.
- **Dependencies**: Task 16.3
- **Acceptance Criteria**:
  - Seeded route IDs match validated and enabled model catalog entries.
  - Current staging model IDs are accepted without requiring a new catalog
    migration.
  - Disabled, discarded, or unknown model routes are not tenant-selectable.
- **Validation**: Focused test and current OpenRouter/catalog check.

### Task 16.5: Execute Staging Reset

- **Location**: staging host and deployed image
- **Description**: Deploy reset support if required, stop the staging app, run
  the release reset from the deployed image, and restart or redeploy the app.
- **Dependencies**: Task 16.4
- **Acceptance Criteria**:
  - Staging database is recreated from migrations.
  - Model catalog seed baseline exists after reset.
  - Owner login exists after reset so the admin dashboard is usable.
  - Old conversation labels/dashboard state are gone.
  - No tenant, widget, origin, or e-commerce records are seeded.
- **Validation**: Migration, health, seed summary, and clean-count checks.

### Task 16.6: Verify Clean Baseline And Close Sprint

- **Location**: this plan, staging runbook, final handoff
- **Description**: Confirm the reset staging app is healthy and record the
  resulting commit, deployment/reset evidence, checks, and residual risks.
- **Dependencies**: Task 16.5
- **Acceptance Criteria**:
  - Admin dashboard/chatbot screens no longer show stale bad labels.
  - OpenRouter model catalog rows exist and current staging routes are
    selectable.
  - One active owner can log in to the admin dashboard.
  - No tenants exist until an owner creates them after deploy.
  - Chat sessions/conversations are empty after reset.
  - Any widget or Rails storefront smoke is deferred until owner-managed tenant
    and store setup is complete.
  - Sprint 16 closure notes are added to this archived plan.
- **Validation**: Focused local checks, `mix precommit`, staging health, and
  compact staging smoke.

**Demo/Validation**:

- Staging can be reset with a deployed-image command path and returns to a clean
  owner-ready model-catalog baseline without tenants, stale conversations, or
  unsafe seed data.

## Sprint 16 Closure

Sprint 16 closed on June 8, 2026 after correcting the seed contract to be
model-catalog-only, adding release-level owner bootstrap, deploying the
corrected image, and resetting staging to an owner-ready clean baseline.

### Scope Correction

- The initial Sprint 16 seed implementation created owner, tenant, origin,
  widget token digest, widget settings, and a Spree e-commerce connection. That
  was corrected before closure.
- The final seed contract creates or updates only global OpenRouter model
  catalog rows.
- Owner bootstrap remains separate from seed data, but the release bootstrap and
  reset commands run it from `ADMIN_EMAIL`/`ADMIN_PASSWORD` so owners can use
  the admin dashboard immediately after setup.
- Tenant, widget, storefront origin, and e-commerce connection setup remain
  owner-managed after deploy.

### Implementation

- Added release `seed`, `bootstrap`, and `reset` commands plus release overlay
  scripts.
- `bin/bootstrap` now runs `migrate -> seed -> bootstrap owner` for
  non-destructive production or staging setup.
- `bin/reset` now runs `drop -> create -> migrate -> seed -> bootstrap owner`
  for the configured database.
- `priv/repo/seeds.exs` delegates to `ChatbotHubVe.Seeds`.
- `ChatbotHubVe.Seeds` now upserts the global OpenRouter model catalog only and
  does not create tenants, credentials, API keys, widget settings, e-commerce
  records, conversations, usage rows, or synthetic dashboard history.
- Sprint implementation commits:
  - `a97bb612b769c445e60abf4e34a27f98f12b71f5`: initial reset support,
    superseded for seed scope.
  - `5279e51608b7fe3227d461c820e49a63a2be56c1`: final model-only seed
    contract, superseded for one-command owner readiness.

### Validation

- Focused seed and release tests: 5 tests, 0 failures.
- Broader local precommit gate: 939 tests, 0 failures.
- Staging deployed image:
  `9dfe1c644c0c1b44266b12d5c6f641393f50efc3`.
- Staging health: `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- Admin entry: `/admin` redirects to `/admin/login`; `/admin/login` returns
  HTTP 200.
- Owner authentication check: `owner_auth_ok: true` using configured staging
  env credentials without printing them.
- Staging reset completed from the deployed image with seed summary:
  - `model_catalog.seeded_count`: 8
  - `model_catalog.updated_count`: 8
  - `model_catalog.route_count`: 8
- Final safe aggregate counts after reset:
  - users: 1
  - owners: 1
  - tenants: 0
  - origins: 0
  - API keys: 0
  - widget settings: 0
  - e-commerce connections: 0
  - catalog products: 0
  - catalog sync runs: 0
  - chat sessions: 0
  - chat turns: 0
  - chat messages: 0
  - LLM attempts: 0
  - usage events: 0
  - OpenRouter models: 8
  - selectable OpenRouter routes: 8
- Current staging runtime routes were present and available for future tenant
  selection:
  - `openrouter/openai/gpt-oss-120b`
  - `openrouter/openai/gpt-oss-20b`
  - `openrouter/google/gemma-4-26b-a4b-it`

### Residual Risks

- There are intentionally no tenants or widget/e-commerce records after reset.
  Storefront widget and admin correlation smoke are deferred until the owner
  creates tenant/store configuration.
- Staging still uses raw HTTP and direct port publishing; deploys continue to
  require the documented stop-then-deploy sequence.

## Testing Strategy

Focused backend/context checks:

```bash
mix test test/chatbot_hub_ve/admin_operations_test.exs
mix test test/chatbot_hub_ve/admin_operations/
mix test test/chatbot_hub_ve/accounts_test.exs
```

Admin HTTP/LiveView checks:

```bash
mix test test/chatbot_hub_ve_web/admin_auth_test.exs
mix test test/chatbot_hub_ve_web/controllers/admin/
mix test test/chatbot_hub_ve_web/live/admin/
mix test test/chatbot_hub_ve_web/components/
```

Asset and project gates:

```bash
mix assets.build
mix precommit
```

Compact local browser checks:

```bash
cd .qa/web
BASE_URL=http://localhost:4000 PLAYWRIGHT_RESPONSIVE=true \
  npx playwright test tests/admin-*.spec.* --reporter=dot
```

Staging uses environment variables for URLs, owner credentials, tenant IDs,
public correlation IDs, and live-workflow opt-in. Never commit or document
those values.

Security coverage:

- Owner-only HTTP/LiveView auth and stale-session denial.
- Tenant-scoped session, turn, attempt, analytics, and export reads.
- Cross-tenant public/internal ID rejection.
- Recursive sanitization and prohibited key/value rejection.
- No raw prompt/provider/transcript/secret values in HTML, payloads, logs,
  audit, exports, URLs, or artifacts.
- CSV formula injection and export limits.
- Internal-only return targets and redirects.

Browser coverage:

- Global and tenant workspace navigation.
- URL filters, history, refresh, and filtered-empty states.
- Conversation to session to turn to attempt journey.
- Summary, Diagnostics, and Raw safe metadata.
- Safe JSON/XML indentation, copy, and downloads.
- Keyboard/focus/headings/landmarks/labels/disclosures/mobile menu.
- Desktop 1366x900, tablet 768x1024, phone 375x667, short phone 375x430.
- No page overflow, overlap, console error, or unexpected failed request.

## Sprint Completion Gate

Each Sprint is complete only when:

- Tasks/acceptance criteria are complete or explicitly deferred.
- Focused tests pass.
- Browser QA runs for visible changes.
- The diff is reviewed for scope, secrets, misleading labels, unsafe logs,
  unrelated changes, and module size.
- One Sprint-specific commit is created.
- Handoff lists files, validation, commit, deviations, remaining Sprints, and
  the recommended next Sprint.

## Potential Risks And Gotchas

- Owner consolidation destroys old development role labels. Record counts, not
  emails; rollback cannot reconstruct prior role values.
- Global views can leak tenants. Expose only approved aggregate/resource fields
  and re-enter scoped contexts for details.
- Raw safe metadata can be mistaken for provider data. Use explicit labels,
  allowlisted contracts, and prohibited-heading tests.
- Pretty XML can reconstruct content if designed incorrectly. Serialize only
  safe structures; never parse prompt strings or reverse hashes.
- Clipboard can copy hidden content. Copy only the visible safe representation.
- Exports increase exfiltration risk. Require owner auth, scope, allowlists,
  sanitizer, caps, safe headers, content-free audit, and tests.
- URL filters can become unbounded/open redirects. Strictly parse ranges,
  page sizes, and internal return paths.
- Diagnosis can overstate certainty. Use versioned precedence, evidence,
  recovery awareness, and `unknown`.
- Analytics can misrepresent history. Label coverage dates/missing data and
  never fabricate attribution.
- Broad modules make visual rewrites risky. Characterize, extract read models,
  migrate one journey at a time, and keep redirects.
- Responsive conversion can hurt desktop scanning. Keep wide comparison tables
  and use mobile record layouts only when constrained.
- Accessibility tooling can trigger unnecessary dependencies. Start with
  semantics/component/Playwright assertions.
- Staging can consume quota/capture content. Use one synthetic bounded scenario,
  explicit cap, safe IDs, and failure-only artifacts.
- Route changes can break bookmarks. Keep redirects and a documented removal
  window.
- Full-admin scope can attract unrelated cleanup. Backend work must directly
  support auth, scope, read models, filters, diagnosis, analytics, export,
  performance, or UI correctness.

## Rollback Plan

- One commit per Sprint permits independent reverts before dependencies build.
- Owner auth rollback must revert plug/on-mount, role validation, and constraint
  together. Converted development users remain owners.
- Read-model extraction retains temporary delegates until canonical pages pass.
- Canonical routes retain redirects; a failing canonical route may temporarily
  point to the old scoped/authenticated LiveView.
- UI shell/components can revert without domain data changes.
- Analytics/index migrations are independently reversible and never drop source
  audit data.
- Export routes can be disabled while retaining pure builders for diagnosis.
- Staging records the prior healthy Hub release. Roll back Hub first and leave
  Rails unchanged unless evidence identifies Rails.
- Never roll back by reintroducing raw prompts/bodies/secrets/unrestricted
  metadata or non-owner admin access.

## Stop And Replan Criteria

Stop and revise this plan if:

- Role conversion discovers deployed production data or contractual dependence
  on admin/viewer.
- Analytics require a new durable event model or high-lock production backfill.
- Export requires raw transcript, prompt, or provider body access.
- UI correctness requires changing widget API, SSE, postMessage, storage, DOM,
  token, or iframe contracts.
- Investigation requires retry/replay/config mutation actions.
- Routes require weakening tenant scope or arbitrary redirects.
- UI requires React, Vite, a new runtime, or asset-pipeline replacement.
- Staging remediation requires broad LLM runtime/provider/credential redesign,
  destructive production migration, or more than a bounded Phase 51 fix.
