# Phase 51 Admin Contract Baseline

This inventory freezes the admin contract before Phase 51 changes routes,
authorization, read models, or presentation. It was verified against
`lib/agentic_assistant_platform_ve_web/router.ex`, the current admin LiveViews, and their
context calls on 2026-06-07.

This is a characterization artifact, not approval of every current behavior.
Items marked as liabilities are expected to change in later Phase 51 Sprints.

## Authorization Baseline

- `GET /admin/login` and `POST /admin/login` are available only to signed-out
  browser sessions. Authenticated sessions redirect to `/admin`.
- Every other admin route uses both the `:admin_authenticated` plug pipeline and
  the `:ensure_authenticated` LiveView `on_mount` hook.
- Session lookup rejects disabled users, but all active `owner`, `admin`, and
  `viewer` roles can currently mount every admin LiveView.
- `owner` and `admin` pass `AdminAuth.can_mutate?/1`; `viewer` is read-only.
- Only `owner` may create, rotate, or revoke `integration` and `admin` API keys.
  `owner` and `admin` may manage widget keys.
- The broad role model above is baseline behavior only. Sprint 2 replaces it
  with active-owner-only access.

## Route Inventory

| Current route | Scope and user task | Reads and limits | Mutations and current role | Evidence level | Phase 51 destination |
| --- | --- | --- | --- | --- | --- |
| `GET /admin/login` | Global authentication | Login form only | None | Summary | `/admin/login` |
| `POST /admin/login` | Global authentication | `Accounts.authenticate_user/2`; generic failure | Creates a hashed session token and safe login audit event for any active role | Summary | `/admin/login` |
| `DELETE /admin/logout` | Global session exit | Current operator assign | Deletes the session token and records logout | Summary | `/admin/logout` |
| `GET /admin` | Global operations summary | `AdminOperations.dashboard_summary/0`; first 8 tenants; 5 failed jobs | None | Summary | `/admin` |
| `GET /admin/economics` | Global pricing and margin modeling | All pricing scenarios and global historical usage economics | In-memory calculation for all roles; scenario save for owner/admin | Summary and diagnostics | `/admin/economics` |
| `GET /admin/tenants` | Global tenant directory and provisioning | `AdminOperations.list_tenant_rows/1`; no pagination; filters live only in socket state | Create tenant and default widget settings for owner/admin | Summary | `/admin/tenants` |
| `GET /admin/tenants/:id` | Tenant workspace, widget/settings, and routing configuration | `Tenants`, `Widget`, `AdminOperations.tenant_summary/1`, model catalog, and prompt preview reads; tenant ID is resolved before a `Tenants.Scope` is built | Tenant, origin, widget, routing, expertise, and widget-diagnostic actions for owner/admin | Summary, diagnostics, and unbounded settings/prompt preview liabilities | `/admin/tenants/:tenant_id` and `/admin/tenants/:tenant_id/settings` |
| `GET /admin/tenants/:tenant_id/api-keys` | Tenant token lifecycle | `ApiKeys.list_keys/1`; tenant-scoped; no pagination | Widget keys for owner/admin; integration/admin keys for owner only; raw token shown once | Summary and one-time secret handoff | `/admin/tenants/:tenant_id/settings/api-keys` |
| `GET /admin/tenants/:tenant_id/connections` | Tenant e-commerce connection settings | `Ecommerce.list_connection_settings/2`; tenant-scoped; encrypted credentials redacted; no pagination | Create, update, and disable for owner/admin | Summary and diagnostics | `/admin/tenants/:tenant_id/integrations/connections` |
| `GET /admin/tenants/:tenant_id/catalog` | Tenant catalog search and status | `Catalog.list_products/2`; tenant-scoped; no pagination; filters live only in socket state | None | Summary | `/admin/tenants/:tenant_id/knowledge/catalog` |
| `GET /admin/tenants/:tenant_id/catalog/:product_id` | Tenant product and chunk inspection | `Catalog.get_product/2` and `RAG.Chunks.list_chunks/2`; both tenant-scoped | None | Summary and Raw safe metadata | `/admin/tenants/:tenant_id/knowledge/catalog/:product_id` |
| `GET /admin/tenants/:tenant_id/sync-runs` | Tenant sync activity and manual enqueue | Active scoped connections and up to 50 recent sync runs | Enqueue catalog sync for owner/admin; credentials resolved server-side | Summary and diagnostics | `/admin/tenants/:tenant_id/integrations/sync-runs` |
| `GET /admin/tenants/:tenant_id/rag` | Tenant index health and reindex operations | Scoped RAG summary; 10 recent failed and pending chunks; all active products | Product or tenant reindex enqueue for owner/admin | Summary and diagnostics | `/admin/tenants/:tenant_id/knowledge/rag` |
| `GET /admin/tenants/:tenant_id/activity` | Tenant activity and investigation entry point | Scoped aggregates; generally 10 recent rows per category and 12 provider-path statistic groups | None | Summary and diagnostics | `/admin/tenants/:tenant_id` and `/admin/tenants/:tenant_id/llm-operations` |
| `GET /admin/tenants/:tenant_id/chat-sessions/:session_id` | Tenant conversation inspection | `AdminOperations.chat_session_audit/2`; tenant-scoped; reads up to 80 messages and renders the last 10 redacted messages | None | Summary, diagnostics, and Raw safe metadata | `/admin/tenants/:tenant_id/conversations/:session_id` |
| `GET /admin/tenants/:tenant_id/chat-turns/:turn_id` | Tenant turn/workflow inspection | `AdminOperations.turn_audit/2`; tenant-scoped by turn public ID | None | Summary, diagnostics, and Raw safe metadata | `/admin/tenants/:tenant_id/turns/:turn_id` |
| `GET /admin/tenants/:tenant_id/llm-attempts/:attempt_id` | Tenant provider-attempt inspection | `AdminOperations.LLMAttemptAudit.get/2`; tenant-scoped by integer attempt ID | None | Summary, diagnostics, and Raw safe metadata | `/admin/tenants/:tenant_id/attempts/:attempt_id` |
| `GET /admin/jobs` | Global Oban queue health | Global queue counts and 10 recent sanitized failed jobs | Refresh only | Summary and diagnostics | `/admin/system/jobs` |
| `GET /admin/openrouter-models` | Global model admission and route ordering | Model catalog, validation reports, endpoints, and latest runs; status is the only URL-authoritative filter; no pagination | Add, retry, disable, discard, and reorder for owner/admin | Summary and diagnostics | `/admin/runtime/models` |

## Tenant Boundary Baseline

- Tenant routes first resolve the tenant record from the path and then construct
  `Tenants.Scope`.
- Session, turn, attempt, product, API-key, connection, sync, and RAG context
  reads apply that scope inside the context/query layer.
- A session, turn, or attempt ID from tenant A returns not found when requested
  through tenant B. Characterization tests preserve this behavior.
- Global resources are limited to the dashboard, economics scenarios, Oban
  health, OpenRouter model admission, and the tenant directory.
- Raw tenant IDs in paths are navigation identifiers only. They are not
  sufficient authorization for tenant-owned resources.

## Mutation Baseline

| Area | Mutations | Audit behavior | Current authorization |
| --- | --- | --- | --- |
| Tenants | Create/update tenant; add/disable origin | Sanitized tenant status, tier, or origin | Owner/admin |
| Widget and routing | Update widget experience and LLM routing; diagnose install | Allowlisted configuration counts/status; submitted widget token is not retained | Owner/admin |
| Assistant expertise | Update structured tenant expertise | Counts and enabled state only; expertise text excluded | Owner/admin |
| API keys | Create, rotate, revoke | Type and prefix metadata; no raw token or digest | Widget: owner/admin; integration/admin: owner |
| Connections | Create, update, disable encrypted settings | Provider, URL, credential status/source; no credential | Owner/admin |
| Catalog/RAG | Enqueue sync or reindex jobs | Tenant/resource identifiers and bounded counts | Owner/admin |
| Economics | Create/update pricing scenarios | Provider, model, active state | Owner/admin |
| Models | Add, retry, disable, discard, reorder | Model ID, state, direction, and counts | Owner/admin |
| Jobs and audit pages | Refresh or navigate only | No mutation audit | All active roles |

No current audit screen offers provider retry, replay, prompt editing, job
cancellation, or e-commerce mutation.

## Evidence Classification

### Summary

Allowed summary fields currently include safe public IDs, tenant names, status,
tier, timestamps, counts, queue state, provider/model slugs, route position,
normalized token usage, estimated/provider cost, latency, and broad failure
classes.

### Diagnostics

Current diagnostics include bounded redacted recent messages, workflow steps,
workflow-state projections, retry/fallback metadata, retrieval traces, prompt
budget estimates, model validation summaries, and safe provider correlation
identifiers.

### Raw Safe Metadata

Current raw-safe surfaces include recursively sanitized JSON projections,
prompt-manifest structure, workflow snapshot details, structured-output audit
JSON, redacted attempt I/O projections, and product metadata. Later Sprints must
keep the label `safe`, enforce explicit field allowlists, and preserve bounded
rendering/copy/export behavior.

### Prohibited

The browser and future exports must never receive raw prompts, reconstructed
provider requests, raw provider responses/errors, hidden reasoning, raw tool
arguments/results, unredacted customer messages, permanent full transcripts,
credentials, authorization headers, cookies, raw token digests, or raw widget,
integration, admin, provider, and session tokens.

### Obsolete Or Misleading Baseline

- Attempt copy that says `Exact backend request body after audit sanitization`
  overstates the evidence. The stored object is a sanitized structural
  projection, not a guaranteed exact provider body.
- `Provider request JSON` and `Provider output JSON` need explicit `safe`
  labeling and projection language.
- `Exact safe prompt manifests` may be read as prompt-content availability.
  The view contains structural prompt metadata only.
- Tenant `Effective prompt preview` renders deterministic contract and tenant
  expertise text. Phase 51 must remove raw prompt-like browser exposure and
  replace it with safe structural evidence.
- Tenant `settings_json` is an unbounded operator-facing JSON editor. It is not
  a Phase 51 presentation contract.
- Tenant and catalog filters are socket-local rather than URL-authoritative.
- Most growing tables are unpaginated.
- Session copy says `Last 5 retained client/model turns` while the read model
  renders the last 10 retained messages. Phase 51 must use one explicit bounded
  contract and matching copy.
- Resource-not-found handling is inconsistent: audit routes raise not found,
  while product detail redirects with a flash.
- Role labels and viewer-specific denial copy become obsolete when Sprint 2
  enforces owner-only access.

## Characterization Coverage

- `test/agentic_assistant_platform_ve_web/admin_auth_test.exs` covers protected routes,
  authenticated role access, disabled sessions, tenant-not-found behavior, and
  cross-tenant session/turn/attempt rejection.
- Existing focused LiveView tests continue to characterize dashboard, tenants,
  settings, models, economics, jobs, catalog, RAG, connections, sync, and safe
  audit rendering.
- `.qa/web/tests/admin-phase-51-baseline.spec.mjs` covers the owner login and
  dashboard-to-tenant-to-session-to-turn-to-attempt journey plus settings,
  models, economics, and jobs at desktop, tablet, phone, and short-phone
  viewports.

## Responsive Baseline

The synthetic browser run passes navigation, landmark, heading, console-error,
failed-request, and failed-response checks at all four target viewports. It also
records current document overflow as a JSON test annotation so later responsive
work can remove known defects without losing the baseline:

| Viewport | Current document overflow |
| --- | --- |
| Desktop, `1366x900` | Session audit: about `76px` |
| Tablet, `768x1024` | Session audit: about `165px` |
| Phone, `375x667` | Dashboard `111px`; tenant `47px`; session `550px`; turn `90px`; models `106px`; economics `318px`; jobs `58px` |
| Short phone, `375x430` | Same horizontal overflow profile as phone |

The primary observed causes are the wrapping admin header/navigation on phone
and long, non-wrapping audit/table values, especially the context-policy value
on the session page. These are recorded liabilities for the responsive shell
and workspace Sprints, not Sprint 1 UI changes.
