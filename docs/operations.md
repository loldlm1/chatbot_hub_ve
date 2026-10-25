# Operations and local acceptance

## Local resources and checks

Read [README](../README.md) for prerequisites. Resolve actual repository roots;
independent worktrees need not have all siblings. Use private environment values,
selected owned databases/storage and loopback listeners. Preserve unknown/active
user resources, shared caches and recovery material.

```sh
mix test path/to/relevant_test.exs
mix precommit
mix quality.agent
```

`mix precommit`: format, warnings-as-errors compile, `deps.unlock --unused`, xref,
module-size gate and tests. It may change `mix.lock`; review exact lock deltas.
`mix quality.agent`: dependency audit, Sobelow, Credo, size, Dialyzer and Doctor in
fail mode. Do not reduce thresholds or waive failures. Exact Dialyzer annotations
in `.dialyzer_ignore.exs` retain two source-located Ecto.Multi opacity findings
under Elixir1.19.6/OTP28.5.0.8; obsolete filters were removed after the
upgrade and runtime retirement. `list_unused_filters: true` rejects stale filters. Reassess them on toolchain/code
changes rather than broadening suppression.

A PLT can retain paths to a removed toolchain despite matching version labels.
In an owned disposable workspace, resolve the existing Mix archive directory before
selecting a fresh private `MIX_HOME`; point `MIX_ARCHIVES` to that existing directory
and rerun quality. Rebuild only that workspace's owned project PLT/hash files.
Preserve shared and foreign caches. This isolates analysis storage without changing
checks, thresholds or source annotations.

`mix setup` creates/migrates the selected dev DB, initializes the owned database and builds
assets. `mix test` creates/migrates its test DB. `mix ecto.reset` drops data:
never use it against preserved data. For isolated checks, choose a unique absent
`MIX_TEST_PARTITION`; the DB is `agentic_assistant_platform_ve_test<SUFFIX>`.
Development `PGDATABASE` does not select test DB. Supply PG credentials privately.

Compile/build required test assets once when missing (`MIX_ENV=test mix assets.build`).
Assets use npm-managed Tailwind and esbuild aliases. Do not disable optimization
or add alternate widget bundles as a runtime workaround.

New provider setup uses native Bandit HTTPS. Create an owned local CA and signed
localhost certificate outside Git; keep keys private and browser trust scoped to
the test context. Set `ASSISTANT_TLS_CERT`, `ASSISTANT_TLS_KEY`,
`ASSISTANT_PUBLIC_ORIGIN=https://localhost:4443` and `PORT=4443` privately before
starting Phoenix. These options apply after production defaults, disable HTTP,
and set the exact LiveView origin. Outbound provider certificate verification
stays enabled; a local CA never becomes a provider verification bypass.
Container HTTPS health checks can use `ASSISTANT_TLS_CA` for this local CA only;
it does not change the provider trust store.

For a local official OpenAI sign-in, also set `ASSISTANT_OAUTH_LOOPBACK_PORT`
to an unused local port (for example 1455). Its separate listener binds only
127.0.0.1 and `/auth/callback`; it has no message routes or request-payload logger.
The owner models panel checks that listener before generating a sign-in URL.
Select the tenant/organization, connect and complete the official sign-in. The
owner panel updates current-session progress automatically for up to five minutes;
manual refresh resumes expired polling. Discover account models, choose a profile,
select an advertised model and supported reasoning effort, save, then explicitly
verify inference for each profile. Discovery and verification never queue another
operation merely because the page polls. Unsupported tools/reasoning/context metadata fails closed. Discovery
normalizes native reasoning-effort objects and explicit parallel-tool support;
unknown capabilities, hidden models and unsupported transport efforts stay unavailable.
Rediscovery preserves only unchanged exact selections and valid current proofs.
Model selection and account connection remain pending until completed inference is verified.
Use **Refresh OpenAI session** to request a one-shot background renewal, including
before expiry. Progress is bound to the current owner session and exact credential
version; page updates never renew or verify automatically. Successful renewal keeps
the current catalog/choices but clears old proofs: explicitly verify storefront
and admin again. Unknown, abandoned or expired rotating refreshes require sign-in;
they never replay a potentially consumed refresh token. Expiry updates even on an
idle panel; reconnect if the saved refresh grant is no longer accepted.
Local real acceptance on 2026-10-24 completed exact storefront gpt-6-luna/low
and admin gpt-6.1-sol/medium proofs through saved official OAuth. A real widget
conversation used lexical catalog retrieval, live facts and one grounded product
card; a native staff-authorized admin conversation read products using MCP.
Native owner-requested renewal then completed fresh proofs for both exact profiles
under the new credential version. Each proof recorded one actual completed OpenAI
send; saved catalog and selections survived renewal. No commerce mutation or
OpenRouter fallback was used. Credential rotation requires
fresh proofs; expired credentials cannot send despite a historical proof.
A Plus login alone does not establish hosted commercial eligibility.

The compatible dependency closure removes unused LangChain and replaces the two
Cloak wrappers with the regression-tested native GCM boundary. Cowlib uses exact
upstream security commit `4401b858f2229abb3ea115c60924f6c77e5f8aa3`; Git pins need
separate source/regression review because the Hex dependency audit omits them.

Docker uses the pinned builder image and a bounded Hex package cache. An optional
read-only `xla_cache` named build context can contain the matching public
`xla-cache.tar.gz` dependency archive; it is never a credential or runtime file.
Without that context, the upstream XLA download remains the default.

## Agent runtime validation

The compatibility foundation was validated locally on 2026-10-23:

- Elixir1.19.6/OTP28.5.0.8: `mix precommit` passed 1,547 tests; all six
  `mix quality.agent` gates passed without weakened thresholds.
- Real BeamWeaver execution covered incremental tools, cancellation, portable
  compaction and checkpoint serialization followed by restored tool execution.
  The later durable increment supplies shared scheduling and fencing.
- Native production assets/release, the pinned Docker build and TypeScript passed.
  Chromium desktop, 390px mobile and keyboard checks passed over native HTTPS,
  including model denial, disconnect and secret-free remount. Outbound certificate
  verification remained enabled; no remote service was deployed.
- Initial synthetic acceptance left live OAuth pending; the later real local
  acceptance above now proves only the named exact account/profile calls.
  These are historical foundation checks, not proof of live provider access.

The additive replacement runtime is disabled by default. Its execution queues
separate root runs, bounded children and recovery maintenance. A 15-second lease
is renewed every five seconds; stale workers cannot commit output, and recovery
does not erase in-flight provider liabilities. Root limits are 50 storefront plus
five admin across the platform, with five storefront/one admin per tenant and
one active run per conversation. These are execution limits, not account counts
or provider entitlements. Storefront/admin roots allow six/24 actual provider
calls, eight/40 tools and zero/two read-only children respectively.

For the explicit two-node regression, select the owned
`agentic_assistant_platform_ve_test_codex_agent_cluster` database through
`AGENT_RUNTIME_CLUSTER_TEST_DATABASE_NAME` before startup, then run
`mix test test/agentic_assistant_platform_ve/agent_runtime/cluster_recovery_test.exs test/agentic_assistant_platform_ve/agent_runtime/provider_recovery_test.exs test/agentic_assistant_platform_ve/agent_runtime/lease_concurrency_test.exs test/agentic_assistant_platform_ve/agent_runtime/inference/financial_concurrency_test.exs --include agent_cluster`.
This selects a normal connection pool; ordinary tests retain SQL Sandbox and
exclude the cluster cohort. Use at least three online schedulers so the pool can
hold five independent race connections plus its coordinator. Stop only owned
peers/workers and clean exact synthetic IDs after the cohort.

The owner provider panel exposes the tenant fallback toggle and current UTC
allowance status. Pricing qualifications are server-owned and empty by default:
catalog averages do not establish a maximum charge. Unknown charges remain held;
generation reconciliation has bounded retries and never changes accounts. A
reauthorization error or missing generation ID requires investigation, not a
refund. Conflicting generation identity and violated pricing bounds keep further
fallback disabled even after toggling the feature. Preserve the ledger and its
originating credential evidence when draining or rolling back this increment.
Set `WIDGET_TRUSTED_PROXY_CIDRS` only for known infrastructure; the default trusts
the socket peer. Shared abuse-counter pruning is bounded and runs independently
of replacement-runtime admission.

The durable foundation passed 1,600 tests and all six quality gates locally on
2026-10-23. A separate two-node recovery test and five-connection PostgreSQL race
passed: one reservation won the final USD 1. All five additive migrations passed
rollback/re-migration against empty owned runtime storage. Assets/release and
TypeScript passed. Native HTTPS Chromium covered owner toggling, persisted
remount, revoked-session denial, keyboard use and 390px layout with no page
errors. These checks use synthetic fixtures; see the later bounded real acceptance above.

The native store cutover passed locally on 2026-10-23: `mix precommit`
reported 726 tests, zero failures and two deliberate cluster exclusions; all six
`mix quality.agent` gates passed without weakened thresholds. The separate
recovery/accounting cohort passed on two BEAM nodes. TypeScript, production
assets and the native release passed.

A fresh owned database passed all ten cutover migrations, rollback and
re-migration. Restored columns, constraints and indexes match the prior schema;
retirement refuses executing legacy jobs and removes only the five retired
worker identities after cancellation. Eighteen obsolete assistant tables are
retired without `CASCADE`; historical migration bytes remain unchanged. Rollback
restores empty schema, not removed development rows or jobs. Preserve unresolved
financial liabilities and use the matched code/schema rollback point.

Native HTTPS Chromium covered widget loading, an actual synthetic native run,
SSE completion, cancellation, redacted snapshot restore, 390px layout, keyboard,
teardown and scoped owner diagnostics with zero page errors. Synthetic readiness
was disabled and its widget key revoked afterward. This does not prove real
OAuth inference or the later admin/retention/capacity increments. Debug-log
regressions cover native widget persistence and both public search aliases.

## Project agent and visual review checks

Project roles and skill routing live in [AGENTS.md](../AGENTS.md#specialists-and-committed-guidance).
Use `ve_phoenix_researcher` for domain evidence, `ve_widget_typescript` for widget
runtime concerns, `ve_web_frontend` for design/UX and assigned UI implementation, and
`ve_platform_reviewer` for independent review of any assigned helper output and
the main implementation. Main owns decisions/config/engine/browser/state/release
and accepts the frontend handback. Planning and three advisors remain read-only;
at most two helpers run concurrently. Global generic roles remain separate;
task labels alone do not select the profile.

After profile changes, use a fresh native client/thread and verify discovery from
both the Git root and a nested directory such as `assets/`. Each profile resolves
`git rev-parse --show-toplevel` before reading project-relative documents/skills.
Record native role/model/effort metadata and actual committed SKILL.md reads;
exercise both frontend specialists from nested cwd. Config parsing, a helper's
self-report or a daemon-wide agent list cannot replace this evidence. A missing
role or stale tool roster needs a fresh supported client/reload, not a silent
generic-role substitution. Provider and permissions remain inherited.

For an authorized visual change:

1. Frontend proposes coherent directions/references and explains the human task,
   typography, palette, hierarchy, composition and motion tradeoffs. Main resolves
   required design choices and assigns exact UI source/assets/tests. Frontend
   implements within that scope and returns its diff/checks; main reviews and
   accepts the handback. Technical correctness and aesthetic quality both matter.
2. Main runs the applicable native checks, then captures the real local UI using
   existing Playwright and safe fixture data. Select relevant desktop/tablet/phone
   and loading/empty/error states; compare before/after when available. Save images
   outside Git in private task storage. Playwright's normal failure-only screenshots
   do not supply deliberate successful captures; confirm page/assets are ready.
3. Frontend and reviewer independently open relevant files with native `view_image`,
   naming each image actually inspected and its viewport/state. Findings cite
   visible observations and distinguish aesthetic judgment from observed usability.
   Image filenames, summaries and passing tests do not prove image inspection.
4. Main reconciles findings, assigns corrections and reruns invalidated checks/captures.
   Add keyboard/focus, semantic/accessibility and interaction evidence as needed;
   screenshots cannot establish those behaviors or real-human comprehension.

Use bounded evidence and the [debugging protocol](#debugging). Avoid credentials,
private transcripts/prompts, raw provider/tool bodies and sensitive UI state in
captures. A logged-out `/admin/login` GET in a fresh context can demonstrate the
capture/image-inspection route without owner or tenant fixtures; it does not
validate other application surfaces or a design improvement. Check the configured
browser executable before capture: an installed Playwright package does not prove
its matching browser is present. Report missing runtime/browser/image access and
leave the affected acceptance incomplete rather than inventing visual results.
No new service, browser installation, dependency or redesign follows implicitly.

## Onboarding and derived catalog

1. Create/update the internal owner with privately supplied `ADMIN_EMAIL` and
   `ADMIN_PASSWORD` via `mix accounts.create_operator`. It enforces owner role,
   rejects role overrides and preserves status unless explicitly changed.
2. Create the active tenant and its active commerce connection in `/admin`.
   Use exact source/store identity, encrypted bearer and a reachable scoped Rails
   base URL. Legacy `runtime_env_var` references resolve only on the server.
3. Set `metadata.public_storefront_base_url` to the actual Next origin/base path.
   Never publish product URLs pointing to the internal Rails commerce interface.
4. Enqueue catalog sync in the tenant integration UI; inspect completed page count,
   status and product/chunk state. Never infer successful full completion from an
   enqueued job or a first page. Failed partial sync cannot delete unseen products.
5. Create separate catalog-read/events keys with minimal scopes. Supply search
   URL/token only to the Next server. Rails callback preferences point to Phoenix
   with exact `source_store_id`; its event token uses a private server env reference.
6. Widget enablement is separate: allowed parent origin, low-privilege widget key,
   install snippet and exact native profile proof. Search success is not chat
   readiness. Raw keys are shown once; rotate/revoke through owned admin controls.

Bounded retrieval inspection:

```sh
mix rag.reindex_chunks --tenant-public-id <tenant-public-id> --dry-run
```

Omitting reindex `--dry-run` enqueues mutation of derived state. Real inference
and Bumblebee/model downloads require deliberate configuration/cost scope.
Durable work belongs in Oban; inspect scoped owned jobs and bounded retry reasons.
Chat/raw-memory/retrieval pruning and the hourly runtime content pruner enforce
source-bound content deadlines. Usage, integration, accepted safe memory and
content-free action/financial audit retain their separate policies.

## Native agent operations

Use `/admin/runtime/models` for scoped provider connections and exact model/
reasoning proof. Account registration, model discovery and completed inference
are different states. Unverified connections stay unavailable. The application
kill switch is `:agent_runtime, enabled: false`; no builder assignment or old
workflow/bootstrap/model-probe task is required or supported.

Native conversation/turn diagnostics show safe runs, actual sends and coverage.
Unknown provider cost is unavailable, never zero. Usage projection retries cannot
undo a financial settlement; inspect native reservations for billing truth.
Cancellation and retry retain generation fencing. Recover only owned work;
never erase unknown liabilities or replay a send to repair a missing result.

The storefront, admin and background memory paths use BeamWeaver/ReqLLM. Native
admin delegation, planning, read-only children, exact approvals and receipt-based
reconciliation are implemented. The private admin frame and `/admin/agent-runs`
monitor show bounded first-party traces, with content only on explicit expansion.
Native merchant access requires current staff trace permission and exact store
binding. The hourly `PruneAgentTraceContentWorker` removes expired checkpoint,
pending-write, tool/trace, approval and child bodies while preserving unknown
holds; chat/raw-memory/retrieval workers cover their own copies. Deadlines are at
most 30 days and cannot be renewed by copying. Read guards apply before cleanup.

Local trace/retention validation passed 782 native tests and all six quality
checks, plus three migration up/down/reapply checks with exact schema rollback.
Nine pinned-certificate Chromium checks cover the served frame/widget on desktop,
390px and keyboard paths. Private frame APIs were synthetic in that browser
cohort; native cross-service MCP evidence is separate. The subsequent native
Rails dashboard increment passed its full 951-test suite, native per-staff consent,
qualified single-use writes and receipt reconciliation over local HTTPS. Nine
bounded browser cases cover store switching, logout, revocation, trace denial and
synthetic provider limits/fallback. These establish local integration behavior.

On 2026-10-24, the isolated synthetic capacity cohort completed 25 waves / 1,375
roots in 610.7 seconds across two BEAM nodes, with all 50 storefront/five admin
roots observed active together. Admission-to-first-event p50/p95 was 0.53/1.31s;
enqueue-to-admission p95 was 7.64s and enqueue-to-first-event p95 was 8.04s.
Throughput was 135.1 roots/minute; maximum sampled peer memory was 177.1 MB and
peer database round-trip p95 was 3.38ms. Each peer used eight database
connections and two schedulers. The controlled runner honored native worker
snoozes; it does not establish native scheduler throughput or external inference
capacity. Separate native Oban/node-loss tests cover recovery and unknown funded
dispatches, preserving their financial holds while reclaiming provider slots.

Final local checks passed: `mix precommit` reported 774 tests, zero failures and
31 explicit cluster/capacity exclusions; the separate distributed cohort passed
29 tests, and all six quality gates passed. TypeScript, development/production
assets and the assembled release passed. A fresh owned database applied all 96
migrations; native HTTPS health and the public widget asset passed certificate
verification. Five final native admin browser cases and four desktop/phone
economics/quota checks passed. Seven applied Rails operations matched exactly
seven native Phoenix receipts, with no active roots or unsettled fallback holds.
At that historical checkpoint, live OpenAI OAuth proof remained pending under the user's sequencing
amendment; unverified connections stay disabled.

## Debugging

Read the maintained Rails `docs/observability-debugging.md`, resolving its actual
repository from the umbrella or maintained worktree. The historical
`/home/.../rails_projects` path is obsolete. If the Rails guide is unavailable,
use this bounded protocol and report that limit; do not contact an old host.

Use a unique `debug_session_id` per bounded incident/QA slice, forwarded as
`X-Debug-Session-Id`. Validate `\Adbg_[A-Za-z0-9_-]{8,96}\z`; it is correlation
only, never authentication, owner selection or session identity.

Safe fields: service/environment/release, request ID, validated debug ID, safe
public tenant/chat/turn/retrieval IDs, sanitized method/path/status, duration and
bounded error class. No raw credentials/cookies/auth headers/passwords/customer
messages/transcripts/prompts/provider/tool/webhook payloads, full bodies or signed
blob/document URLs. Scrub values before writing evidence, not after sharing it. Raw SQL parameter
logging is disabled in every environment; connection-error details remain sanitized.
Phoenix also filters message, search, prompt, tool and context fields when request
debug logging is enabled. Use scoped content-free telemetry and retained diagnostics
for investigation.

For an owned private debug bundle, record format, UTC window, local origins,
commits/commands, line bounds and capture status in `manifest.json`; inspect it
first, then browser-console/network JSONL, Sentry notes, then bounded service logs.
Discard and recapture an owned bundle containing secrets. Never request or paste
full logs/env files. Remote capture/deployment commands need separate authority.

Sentry project: `agentic-assistant-platform-ve-phoenix`. Real `SENTRY_DSN`, auth and
release configuration remain private; PII stays disabled absent separate review.
A debug ID connects evidence, not private identities. Browser proof should record
counts/statuses/timings, never sensitive request/response bodies.

## Local compatibility acceptance — 2026-10-22

Candidate branches are local `codex/phoenix-agents-docs-compaction` (Phoenix) and
`codex/phoenix-search-compat` (Next). Rails producer baseline is `0fad6c1`; Next
baseline is `81b71be`. Exact final commits are available through each Git history.
No remote publication/activation was performed.

- Phoenix patched `mix precommit`: 1,489 tests, zero failures. Full quality: six
  gates passed without weakened thresholds. Focused integration tests cover live
  false/zero, cache mode isolation, producer-shaped HTTP contracts, scoping and
  safe complete/failed-page deletion. Rails custom-contract tests: 33 runs,
  173 assertions, zero failures/errors/skips.
- Next: 35 focused mapper/consumer/card tests, 339-file lint and TypeScript passed;
  the final committed projection passed all 417 tests in a separate single-worker
  run. It uses the SDK-required empty variant string; native cards are unchanged.
- Real local Rails feed → Phoenix HttpClient sync used fresh synthetic owned
  databases/storage: USD56 (55 active/one draft), two pages; separate VES store,
  one product. Only owned manual Oban queues/local deterministic document
  embeddings ran. Public search remains lexical, query embeddings off, max five.
- Two Chromium scenarios passed: desktop/keyboard and 390px mobile, each with
  single/multivariant search links and native detail option selection. No search
  card cart requests or server credentials in finite browser/RSC/request/storage
  projections. Correlated searches took 13–138 ms; timeout remained 2,500 ms.
- Real Rails sender callbacks updated exact USD15.75 and soft-deleted derived
  products/chunks; a successful multi-page full sync removed another missing
  source product. The other owner stayed unchanged; LLM attempts remained zero.
- Four further Chromium scenarios passed: valid zero stayed zero despite a
  native Rails match; filtered infinite scroll reached 24 products; real customer
  login/httpOnly cookies bypassed Phoenix; controlled Phoenix unavailability
  fell back to 12 native cards. Filtered/later-page/auth requests had no correlated
  Phoenix call. Wrong key/scope returned 401/403, foreign source-store callback
  422; caller tenant params could not widen search. Native orders/carts stayed zero.

These are bounded local observations, not semantic search quality, load/SLA,
external-provider or widget/chat acceptance. Cold dev compilation/native detail
needed bounded 90-second navigation allowances. Existing Next cacheComponents
runtime-data/prerender and logo aspect warnings remain. No checkout, payment,
PDF issuance, real model/provider trial or production proof was part of this work.

## Recovery and infrastructure

Keep a matched verified set: Git/lockfiles, PostgreSQL backup, media storage,
`TOKEN_DIGEST_SECRET`, `AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY` and runtime
session/provider/auth configuration. A changed API-key digest pepper invalidates stored
API/widget/integration/admin keys; login session hashes are separate. A changed Vault key cannot decrypt old outbound credentials. Preserve
original keys privately. Development/test placeholder keys are not production
recovery material.

Restore only into absent owned local database/storage names. Verify targets,
counts/schema/sequences, representative data/media hashes, owner isolation and
decryption before use; never reset preserved data/workers or replay financial
issuance. Rebuildable catalog is distinct from irreplaceable native financial/account/
audit state. Application image/Git rollback cannot reverse database migration.

Stop admission and owned jobs before reverting code/schema. The legacy-retirement
migration removes only named obsolete assistant tables and their three surviving
attachments, and refuses executing legacy jobs. Its rollback restores empty
schema, not deleted development rows/jobs. Preserve native billing holds and
originating credentials. Native profile/version compatibility and current lease
fences control checkpoint recovery; there is no static fallback or implicit seed
activation. Bootstrap remains explicit and never provisions inference credentials.

No staging or production VPS is currently defined. Future deployment needs its
own infrastructure/domain/TLS, environment-specific secrets, matched backups,
release/DB rollback, scoped smoke/observation and authorization. Old phase host
addresses, model experiments and staging receipts do not establish current
readiness. Live commercial/provider activation, hosting rollout, RAG redesign and Flutter
remain separate future work.

## Admin unknown-effect recovery

1. Stop new writes for the affected conversation. Keep the root and its effect
   ledger intact, including during logout, integration rotation and code rollback.
2. Reconnect through current Rails staff authentication for the same store.
   Native operation permissions are required; platform owner or trace visibility
   alone cannot reconcile commerce effects.
3. Request the scoped effect reconciliation endpoint. Phoenix queries only the
   fixed native operation-receipt route, under the current staff delegation.
   `previewed`, `approved`, `executing`, missing receipts and transport failures
   leave the hold unresolved. Never retry the original tool to discover its result.
4. An exact native `applied` or `confirmed_not_applied` receipt settles the ledger
   and ends the old run, releasing its conversation. A new action requires fresh
   resource state and a new explicit approval. A Git revert does not undo a write.

Session/approval transport regressions use the normal admin test cohort. The
independent callback/revocation race requires the separately owned regular-pool
cluster database and `admin/session_race_test.exs --include agent_cluster`.
No local synthetic result proves eligible OpenAI OAuth inference, commercial
permission, external model throughput or production infrastructure readiness.

For the pinned Spree rc4 native client, register an expansion-closed scope set
(`Spree.permissions.expand_keys(scopes)`) so implied read permissions pass native
consent validation. Qualified stock-label discovery requires native `write_stock`,
while the actual settings change also requires `write_settings`; disclose both
in native consent. `write_stock` is an additional OAuth capability, not an alias
for settings. Phoenix still exposes only the qualified label write. Unsupported
client scopes fail closed; never widen a staff role to make consent succeed.

## Project frontend contract

- Select `ve_web_frontend` for substantial project UI consultation and assigned implementation.
  It adapts the personal `frontend` contract (gpt-6.1-sol/xhigh) with local context.
  Baseline SHA-256: `f6d938d66a473ea20c9b8b8e48a9c0fa632a63b761a839128a659c6b347cd40d`.
  Local profiles are standalone; compare this baseline deliberately after global
  upgrades. There is no automatic inheritance or synchronization of instructions.
- Discover installed `codex-agentic-stack:impeccable` as the primary design workflow;
  keep its shared engine managed by main. No plugin cache paths, copied engines,
  additional design agents or new global installation belong in this repository.
- Planning consultation is read-only. During authorized work main may assign exact
  UI source/assets/tests; main retains engine/browser/config/dependency/Planner/cache/
  release work and final acceptance after full diff/handback and selected checks.
  Research, TypeScript and reviewer roles remain read-only; two helpers total,
  no descendants. Small UI work may stay with main. TypeScript alone does not
  select the frontend; use the technical advisor for concrete async/type/security risks.
- Installation proof uses fresh native root/nested discovery, the exact local role,
  loaded configured model/effort, actual guidance reads, one disposable unimported
  UI edit and main-owned engine context. Metadata is not per-turn model telemetry;
  this smoke does not certify product UI, visual quality or accessibility.

- Setup verified 2026-10-25: trusted root/assets discovery, exact local frontend
  with loaded gpt-6.1-sol/xhigh, completed guidance reads and same-child disposable
  HEEx edit passed. Main accepted and removed the fixture. Shared engine context
  resolved this root; it did not automatically identify the Phoenix visual surface.
