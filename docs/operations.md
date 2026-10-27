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
fail mode. Do not reduce thresholds or waive failures. The seven historical
Dialyzer filters were removed with their obsolete source owners; `.dialyzer_ignore.exs` is empty. `list_unused_filters: true` still rejects
stale filters. Do not introduce broad warning suppression.

Native and Docker builder versions are Elixir 1.19.6/OTP 28.5.0.8. The builder
and runner retain Debian bookworm (`bookworm-20261020-slim`). The matching image
with OTP 28.5 was unavailable; the published patch release is pinned consistently.

`mix setup` fetches dependencies and creates/migrates the selected dev DB without
legacy model/workflow seeds or browser assets. `mix test` creates/migrates its test DB. `mix ecto.reset` drops data:
never use it against preserved data. For isolated checks, choose a unique absent
`MIX_TEST_PARTITION`; the DB is `agentic_assistant_platform_ve_test<SUFFIX>`.
Development `PGDATABASE` does not select test DB. Supply PG credentials privately.

The backend serves only the accepted new owner asset allowlist; build it with the native TypeScript script before browser QA. Retired widget/admin
route tests are removed; retained account/token/audit/search/callback tests stay.
Run heavy Mix gates serially to avoid native compilation/HTTP fixture contention. Run native loopback widget browser/capture fixtures separately from heavy checks; their five-second offline execution budget stays bounded.

The commerce HTTP client explicitly disables redirects and library retries, so an
upstream redirect cannot forward credentials/content to another path. Bypass uses
Cowboy/Cowlib only in tests; its Cowlib override retains the reviewed upstream
structured-header validation fix at `4401b858f2229abb3ea115c60924f6c77e5f8aa3`.
The native regression checks CRLF/non-ASCII rejection. Git pins need separate
source review; they are not covered by Hex version-range auditing.

Hex reports Cloak AES-CTR [CVE-2026-95105](https://cna.erlef.org/cves/CVE-2026-95105.html)
and Cloak.Ecto.PBKDF2 [CVE-2026-94206](https://cna.erlef.org/cves/CVE-2026-94206.html).
This backend configures only authenticated AES-GCM, the CNA's CTR workaround,
and uses no Cloak PBKDF2 fields. Existing credential regressions verify tampered
ciphertext fails closed. These findings concern unused dependency features;
preserve the current authenticated envelope and review applicability again before
adding another cipher or password-derived field. No advisory suppression is added.

## Owner dashboard browser QA

Use Node 24.16 and the existing `.qa/web` Playwright package. Build with
`npm --prefix assets ci --ignore-scripts`, `npm --prefix assets run typecheck`
and `npm --prefix assets run build`. Docker's isolated Node asset stage performs
the same build before the native release; no JS runtime is added to the runner.

Select an absent owned `MIX_TEST_PARTITION` matching `_frontend_<unique>` and
supply private PostgreSQL credentials. Native test commands create/migrate that
partition; never reset a preserved database. Set `OWNER_WIDGET_QA_CONFIG` to an
absent absolute file in an external owned `0700` directory. The launcher writes
its synthetic owner password and tenant identity once, with mode `0600`.

```sh
MIX_ENV=test mix run --no-start --no-halt .qa/web/support/owner_widget_local.exs
./.qa/web/node_modules/.bin/playwright test --config=.qa/web/playwright.owner-widget.config.ts owner-shell.spec.ts
```

Run the browser command separately with the same private fixture path. The
launcher binds only `127.0.0.1:4097` (or explicit `OWNER_WIDGET_QA_PORT`), uses
manual Oban, and creates no real provider/commerce connection. The configured
port must be free; never reuse or stop an unknown listener. Recording is off;
main captures deliberate safe images outside Git and validates keyboard/focus
separately. Stop only the owned launcher when finished. Preserve unknown/user
resources and revoke only the owned synthetic sessions/keys during closeout.

For deterministic shared-widget/owner Assistant QA, additionally select
`OWNER_WIDGET_QA_CHAT_FIXTURES=1` in an owned `_frontend_browser_...` test partition.
The standalone launcher uses a regular connection pool against its disposable committed database; ExUnit keeps its independent Sandbox isolation. Sandbox automatic ownership would retain connections in long-lived HTTP processes and exhaust the fixture pool.
The launcher starts the test-only `owner_widget_chat_fixture.exs` runner for its
synthetic tenant, with native queues manual. It uses the actual `Chat.run_turn`
engine, catalog search tool, accounting and durable events with a supervised
loopback-only HTTP provider fixture and a closed trusted resolver. It cannot use
real credentials, external providers, paid models or external commerce endpoints.
The private fixture includes a narrowly scoped public widget key/module/API URL
for the Next host; explicit local origins are `http://localhost:3001` and
`http://localhost:5173`. A separate ephemeral loopback origin exercises public
module/API CORS from a real host document. Its `/counts` endpoint reports only the
synthetic loopback request count. Simulated answers establish local integration,
not provider or semantic quality.
Use `widget-v2.spec.ts owner-assistant.spec.ts` for that slice. The key lifecycle
browser suite replaces handoff values with noncredential markers before browser
delivery, because Playwright failure snapshots can otherwise capture textareas.

Normal owner Assistant testing requires an explicitly allowed dashboard origin
matching the configured endpoint URL. Start creates a new private preview; Send
is the explicit potentially billable action. There is no auto-provider setup.
Single-cookie-slot conflicts return `preview_changed`; recreate explicitly.
Logout revokes the DB owner session and closes existing streams on revalidation.
Cookie-slot replacement alone is not server revocation of an older cookie.

Owner login failures are generic and rate-limited; every request reloads current
owner authority. Logout and owner switching revoke the old DB token. Owner
responses are no-store and use restrictive CSP. Credential import/recovery and
owner provisioning remain private; no owner password or session token belongs in
arguments, logs, URLs or screenshots.

Setup and Activity use fresh owner authority and server-selected store scope.
Inactive stores remain readable as safe summaries, with mutations denied. Origin
and key IDs are always scoped to that selected store. Organization assignment is
one-time grouping and grants no provider/chat/retrieval inheritance.

The owner key action accepts only widget-chat, catalog-read or catalog-events
purposes and optional future UTC expiry. It returns the raw token once in a
CSRF-protected no-store JSON response; the immediate browser handoff stays in
memory/DOM and clears on navigation. No raw token enters flash/session/storage or
captures. Rotation leaves the old key usable until explicit revoke. A lost response
requires list/revoke/reissue, without automatic retry.

For Setup/Activity browser checks, explicitly set
`OWNER_WIDGET_QA_ACCOUNTING_FIXTURES=1` on the owned launcher. It adds a disabled
synthetic store and two clearly named `synthetic-ui-fixture` accounting rows for
unknown versus explicit-zero cost/tokens. These are direct local fixtures, with no
provider connection, job or wire dispatch. Run `owner-setup.spec.ts` and
`owner-activity.spec.ts` through the same private Playwright config. Receipt cost
is an exact nullable Decimal string; unknown currency/quota remains unavailable.
Domain daily counters are separate from request financial receipts and can lag
until the native scheduled rollup. Status rendering never refreshes a provider,
contacts commerce, syncs or starts inference. Technical credential onboarding and
recovery remain private operations.

### Cross-host companion QA

Validate each adapter in its own checkout with a fresh owned synthetic cohort.
The Next host's `scripts/e2e/widget-fixture.ts` accepts an explicitly selected
private four-field public-widget fixture and clears inherited widget settings in
ordinary VE QA. Its focused `e2e-ve/assistant-v2.spec.ts` suite uses the
actual local ESM/API and offline provider fixture; the production build retains
native remote `import(url)`. Check the sibling's maintained README/harness for
current commands and SDK pins; widget proof is not full commerce acceptance.

The Spree host's dedicated `playwright.preview.config.ts` selects only the DEV
simulation suite at localhost:5173. Its default production config excludes that
suite and retains localhost:3000. The opt-in additive fixture creates a separate
synthetic integration-manager role in the owned clone; original ordinary and
OAuth-only manager roles remain unchanged. Exercise enabled, separately restarted
flag-off and flag-on-production-build route absence. Keep the existing retired
assistant/consent desktop/mobile suite. No real bootstrap/delegation/OAuth/MCP or
provider calls belong in this presentation cohort.

Native owner/widget regression coverage includes short empty-welcome positioning,
reading position across reopen, exact partial/replay handling, draft/focus retention,
terminal create-denial rendering, reduced motion, 125% text resizing and a shorter
viewport plus release of an open modal when its host hides it. Actual desktop,
tablet, phone and short-viewport captures supplement keyboard/async assertions.
These are bounded Chromium checks, not screen-reader, physical mobile-keyboard,
Safari, real-human usability or live merchant/provider acceptance.

Keep fixture credentials, browser evidence and matched DB/media/key handoffs
private outside Git. Record one local commit/rollback parent per sprint. A frontend
source rollback uses reviewed reverts in reverse dependency order; it does not
reset a database, revive a revoked key or restore an obsolete provider ciphertext.
Stop only owned local listeners, revoke owned synthetic authorities and remove
only registered disposable cohorts after validation/commit gates. Preserve recovery
backups, shared caches, current provider generations and unknown resources.

## Rc6 headless compatibility rehearsal

Use the current local checkout of the headless backend and the exact reviewed
Rails/Next pair in the [contract](ecommerce-integration-contract.md#verified-rc6-headless-pair-2026-10-26).
Isolate owned databases, private storage and loopback listeners; preserve existing
user resources and all frozen frontend inputs.

1. Before any application start, select an absent owned development `PGDATABASE`
   and a separately absent `MIX_TEST_PARTITION`. Development and test config use
   `PGHOST`, `PGUSER` and `PGPASSWORD`; they do not read `PGPORT`. Preserve a stable
   private `TOKEN_DIGEST_SECRET` and Base64-encoded 32-byte
   `AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY` outside disposable task storage.
   Omit `PHX_SERVER` for finite commands; its presence enables serving even when
   its value is the string `false`.
2. Create/migrate only the selected development database. Use native
   `mix assistant.bootstrap` with a unique QA identity, an absent 0600 handoff in
   an owned 0700 external parent, a loopback origin and `--sample-product`. It
   creates disabled commerce/no-provider state; repeated identities are refused.
3. Create the store-bound Rails read bearer through its existing integration-token
   domain operation. Pass it privately as `raw_credential` to
   `Ecommerce.create_connection_setting`; reload through
   `resolve_connection_token` and `build_connection`. Match provider
   `spree_store_ve` and exact source-store identity. No credentials in arguments,
   logs, browser storage or committed fixtures.
4. Grant callback access separately through `ApiKeys.create_key`, explicitly
   setting only `integration:catalog:events`. Omitting scopes grants every allowed
   integration scope. Bootstrap's `integration:catalog:read` key cannot callback;
   the events key cannot search. Neither is a staff OAuth/delegation grant.
5. Use the existing HTTP client, catalog sync/worker and scoped contexts for
   producer checks. A temporary private orchestration may enable only its loopback
   endpoint and use Oban's native manual mode; process accepted events through
   `Integrations.Workers.EventWorker` and verify persisted processed state.
   `RAG.Chunks.upsert_product_chunks` supplies real lexical chunks without an
   embedding call. Search itself disables query embeddings and live-facts calls.
   Keep public search, scope denials, duplicate receipts and deletion checks.
6. Keep `RAG_EMBEDDING_PROVIDER=local`, `RAG_BUMBLEBEE_ENABLED=false` and provider/
   Sentry credentials absent. Use synthetic products with exact prices, missing
   prices and zero stock; compare existing Rails finance/identity/media afterward.
   Never use a paid order or issued artifact as callback/delete test material.
7. Finish by disabling the owned synthetic connections, revoking their temporary
   keys/read bearer, canceling only owned pending work and stopping owned listeners.
   Keep the matching database dump, stable keys and source/check receipts privately.
   A source revert cannot decrypt data with replacement keys or undo external work.

The 2026-10-26 run passed 45 focused tests and 52 real boundary checks with no backend
source repair. All six maintained narratives and frozen browser/package/QA inputs
were preserved. Broad `mix precommit`/`quality.agent` repetition was unnecessary
for these documentation-only changes; source/auth/data behavior changes still
require the normal mandatory gates. No live model, frontend build, deployment or
provider credential was used. The future staff bubble requires its own plan.

## Provider transport boundary

`Providers.Model` implements BeamWeaver 1.0.0's native ChatModel contract through
ReqLLM 1.29.0. The singular native assistant now adopts this seam.
Models contain tenant/connection references; a trusted per-call resolver supplies
credentials after ownership checks. ReqLLM dotenv loading is disabled. Invocation
and streaming explicitly disable library retries and use a finite total timeout.
The application guard supplies shared admission, deadlines, cancellation, fallback
and durable accounting above this transport; BeamWeaver owns the tool loop.

OpenAI API-key calls explicitly select the Chat Completions wire protocol; Codex
OAuth uses Responses. `vendor/req_llm` is an explicitly approved local runtime
projection of Hex 1.29.0, with upstream license, package checksums and per-file
hashes in `vendor/req_llm.provenance.json`. Its privacy patches remove raw exception
terms and untrusted usage/detail fields before telemetry emission; known numeric
counts and HTTP status remain. It also reuses the resolved Codex model during
encoding and contains malformed decoder failures. `mix deps.get` selects this
source in local builds and Docker; no mutation of installed package caches is
required. Replace the patches with a verified official release when available.
Logger filtering complements these source patches and does not sanitize telemetry.

An additional narrow ReqLLM adaptation runs the trusted generation/deadline/
cancellation guard inside its supervised streaming task immediately before each
native Finch dispatch, after pool setup. Construction-time checks alone leave an
asynchronous gap. A barrier fixture advances the generation during that gap and
verifies zero HTTP requests. No automatic retry is enabled by this adaptation.

`vendor/finch` pins the 26-file runtime source projection of Finch 0.24.0. Its
provenance file records upstream/package/local hashes and two adaptations:
closed telemetry projection and an opt-in response-header arrival observer. Metadata is projected before emission: no request/response structures,
headers, bodies, accumulators, raw errors or stack traces. Native event names,
numeric timing/status and span identity remain. HTTP/1 and HTTP/2 fixtures cover
normal/streaming failure and exception propagation; Logger filtering also covers
Req/Finch/Mint reports. These patches preserve wire payloads. The header observer records bounded cooldown
facts before a stalled/failing body can hide Retry-After.

OAuth calls supply `auth_mode: :oauth`, an access token and account identity
directly. This bypasses ReqLLM's file-managed OAuth refresh. Stock file refresh
persists plaintext JSON and is unsuitable for application credentials. The
released `ReqLLM.Providers.OpenAICodex.refresh_oauth_credentials/2` callback can
refresh supplied credentials without writing a file; encrypted persistence,
concurrency control and explicit refresh retry accounting must wrap it. Preserve
the original credential source until encrypted import or authorized reconnect,
decryption and real refresh have been verified. Never copy personal CLI auth into
a second refresh authority or into disposable task artifacts.

Raw provider-library diagnostics are replaced before Logger handlers receive
them. Raw BeamWeaver tracing is rejected by the model facade and disabled before native
agent/model/tool capture, including inherited trace context. A Noop exporter still activates raw capture.
OAuth's Codex adapter strips output-token limits: callers must bound stream size,
deadlines and persistence, including summary calls, and measure live behavior.
Provider quota/reset support is unavailable through this selected ReqLLM route.
The [documented account interface](https://learn.chatgpt.com/docs/app-server#auth-endpoints)
belongs to a separate app-server runtime, which is not adopted. The pure quota
observation parser preserves variable windows, multiple buckets and authoritative
reset-credit counts; it performs no request and cannot enable runtime capability.
No reset credit is consumed. Offline fixtures do not prove live OAuth,
refresh, provider spending or inference quality.

## Provider connection onboarding

Use `mix providers.connect` and `mix assistant.status` as shown in README. These
are privileged local operations without HTTP callers. Choose the tenant explicitly
and reload its active scope. The actual running Vault cipher must use a persistent
non-default key. Keep the matching key/database recovery outside Git and disposable
task storage. A changed process environment after boot does not change the cipher.

Import files must be regular, owner-private, bounded to 64 KiB, outside the actual
checkout, with an owned private parent and no symlink ancestors. Default JSON is
an object with `tenant_public_id` and `credentials`; API-key credentials contain
only `api_key`, OAuth contains `access_token`, `refresh_token`, `account_id` and
ISO8601 `expires_at`. Native `auth.json` imports require `--format codex
--dedicated-source`; use an isolated one-off official login into owned private
storage, never an active personal CLI credential file. The native account and
token claims must agree. Decoded claims bind the expected account; only a
successful upstream refresh establishes verified provider identity.

OAuth import remains `verification_required` until refresh succeeds. It schedules
no background work before verification and cannot supply inference credentials.
Keep the source on failure. After successful rotation, verify encrypted decryption
and safe status, then stop the one-off login utility and retire only its owned
plaintext authority. Preserve the latest encrypted generation and key; never put
an old refresh token back over a newer one. API projects cannot be proven distinct
merely by comparing different key strings; there is no shared-account feature.

Normal verified refresh uses the released callback with retries/redirects disabled,
a 10-second maximum HTTP deadline beneath a 30-second lease, a 64-KiB response
collection limit before decoding, and a 60-second scheduling margin. Compression
stays off; unsolicited encoded responses are uncertain. Concurrent jobs/turns use
the same committed lease. Only the current generation/lease can persist rotation
and atomically schedule its successor. Known non-dispatch restores usability;
invalid grant requires reconnect; ambiguous sends/crashes/failed persistence fence
the old token. Recovery jobs or normal demand fence an expired lease without
dispatching it again. Jobs carry tenant/connection IDs and generation only.

Safe status exposes connection mode/state/expiry/error, never credentials or raw
provider errors. `--reconnect <connection-id>` replaces the same tenant-owned
authority and invalidates old generations. Stop refresh producers before source/DB
rollback, preserve the latest credential state and reconnect when required. Git
rollback cannot undo an upstream token rotation.

The current OAuth compatibility route is for local verification. Official guidance
distinguishes local applications from commercial/hosted integrations, for which
[Sign in with ChatGPT](https://developers.openai.com/siwc) has its own access and
client-registration requirements. No hosted integration, registration or deployment
is established by this local implementation.

## Project agent and visual review checks

Project roles and skill routing live in [AGENTS.md](../AGENTS.md#specialists-and-committed-guidance).
Use `ve_phoenix_researcher` for domain evidence, `ve_widget_typescript` for widget
runtime concerns, `ve_web_frontend` for design/UX and assigned UI, and
`ve_platform_reviewer` for independent review of any assigned helper output and
the main implementation. Planning and three advisors remain read-only; frontend
may edit exact assigned authorized UI. Main owns backend/configuration, engine,
browser/state, integration and acceptance; at most two helpers run concurrently.
No new frontend work follows from profile availability. Global generic roles remain separate; task labels alone
do not select the profile.

After profile changes, use a fresh native client/thread and verify discovery from
both the Git root and a nested directory such as `assets/`. Each profile resolves
`git rev-parse --show-toplevel` before reading project-relative documents/skills.
Record native role/model/effort metadata and actual committed SKILL.md reads;
exercise frontend and widget specialists from nested cwd. Changed profile files
need fresh native discovery; parsing alone does not prove activation. Config parsing, a helper's
self-report or a daemon-wide agent list cannot replace this evidence. A missing
role or stale tool roster needs a fresh supported client/reload, not a silent
generic-role substitution. Provider and permissions remain inherited.

For an authorized visual change:

1. Frontend proposes coherent directions/references and explains the human task,
   typography, palette, hierarchy, composition and motion tradeoffs. Main resolves
   required design choices and assigns exact UI files; main owns engine/browser
   orchestration, configuration and final acceptance. Technical correctness and
   aesthetic quality both matter.
2. Main runs the applicable native checks, then captures the real local UI using
   existing Playwright and safe fixture data. Select relevant desktop/tablet/phone
   and loading/empty/error states; compare before/after when available. Save images
   outside Git in private task storage. Playwright's normal failure-only screenshots
   do not supply deliberate successful captures; confirm page/assets are ready.
3. Frontend and reviewer independently open relevant files with native `view_image`,
   naming each image actually inspected and its viewport/state. Findings cite
   visible observations and distinguish aesthetic judgment from observed usability.
   Image filenames, summaries and passing tests do not prove image inspection.
4. Main reconciles findings, makes changes and reruns invalidated checks/captures.
   Add keyboard/focus, semantic/accessibility and interaction evidence as needed;
   screenshots cannot establish those behaviors or real-human comprehension.

Use bounded evidence and the [debugging protocol](#debugging). Avoid credentials,
private transcripts/prompts, raw provider/tool bodies and sensitive UI state in
captures. Retired `/admin` pages cannot supply current browser evidence. Native
browser transport QA for this headless backend belongs to the durable chat sprint;
it must exercise authorization, CORS and streaming behavior with safe data.
Screenshots of JSON do not establish those properties. Historical `.qa/web`
scripts target removed surfaces and are disconnected, not current QA commands.

## Onboarding and derived catalog

1. Select an absent owned development DB and stable private Vault/digest keys;
   run migrations. Never reset the preserved original DB.
2. For synthetic QA, create an owned private directory (`0700`) outside the
   checkout and use `mix assistant.bootstrap` as shown in [README](../README.md).
   It creates a tenant, allowed origin and narrowly scoped digest keys through
   the retained contexts, with an exclusive `0600` one-time handoff. Existing
   files and duplicate QA identities are refused without rotation. No raw key is
   printed, stored in tenant settings, or recoverable from its digest.
3. `--sample-product` creates only a disabled credential-free synthetic commerce
   connection and lexical product chunks. It enqueues no embedding/sync job and
   calls no external service. It is distinct from a real Rails connection.
4. Real commerce setup uses scoped `Tenants`, `ApiKeys` and `Ecommerce` operations.
   Require an active connection, exact source/store identity, encrypted bearer
   and `metadata.public_storefront_base_url` pointing to Next. The scoped owner
   dashboard manages core setup only; credential onboarding and operational
   dispatch remain private. There is no general management REST endpoint.
5. Next receives only `integration:catalog:read`; Rails callbacks receive a
   separate `integration:catalog:events` key. Catalog sync runs through Oban.
   Verify full page completion before missing-product deletion. Failed partial
   feeds cannot delete unseen products or affect another tenant/connection.

Seeding is empty, including release seed operations. The old workflow/memory/model
catalog imports, exclusive workers, queues, cron producers and global fixture
imports are retired. Keep catalog, embeddings, provider refresh, usage and their
six current recovery/retention/rollup cron entries. Chat is enabled after durable
transport verification; no legacy jobs are imported or drained. The one-minute
recovery job settles interrupted attempts without automatic upstream replay.
Retention and safe accounting pruning accept a valid explicit tenant scope or the
trusted global cron; malformed explicit scope fails before any mutation.
The original pre-conversion QA database stays matched to the pre-sprint source.

The terminal migration preserves historical migration bytes and drops 37 obsolete
control-plane tables in explicit FK order without CASCADE. It refuses organization-
owned/null-tenant retained rows rather than inventing tenant mappings. Verify every
historical migration through terminal cleanup against a second absent owned target,
then bootstrap and inspect tables/constraints and retained contracts. Source and DB
rollback are a matched pair; the terminal cleanup deliberately has no down rebuild.

## Disconnected frontend inputs

The active native inputs are `assets/js/{owner,owner_assistant}.ts`,
`assets/js/widget/`, their CSS/TypeScript build, and the isolated
`.qa/web/playwright.owner-widget.config.ts` suite/support launcher. Both existing
package/lockfile pairs serve those inputs. No legacy browser command aliases,
first-party admin/widget bundles, old browser suites or phase launchers remain.
The final frontend pass retired 18 disconnected admin QA/config/launcher files
following searches across all three repositories; their only callers were inside
that retired set. Native owner/widget tests and retained backend 404/security
regressions cover supported contracts. Earlier economics/organization and v1
iframe QA were retired in their owning sprints. Git retains the deleted history.

Only these protected vendor browser inputs remain disconnected and unchanged:

```text
assets/vendor/daisyui-theme.js
assets/vendor/daisyui.js
assets/vendor/heroicons.js
assets/vendor/topbar.js
```

They are not served by the asset allowlist. Protected migrations, schemas,
fixtures, diagrams, upstream skills, engine/vendor bytes and licenses retain
provenance and hashes. Historical acceptance counts below describe their dated
backend baselines; the inventory here describes the delivered frontend.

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
blob/document URLs. Scrub values before writing evidence, not after sharing it.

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

## Durable transport acceptance — 2026-10-26

The v2 adapters passed focused lifecycle, replay, expiry, scope, CORS and privacy
checks. A native HTTP/2 slow-reader test verified that the independent 30-second
subscriber lease terminates a blocked request, reclaims its permit and leaves the
durable turn running. No transport timeout was weakened for that test.

Chromium 151 exercised the actual local API from an ephemeral allowed-origin page:
creation, idempotent acceptance, committed deltas, disconnect/reconnect with a
cursor, one completed terminal, explicit cancellation and one cancelled terminal.
Wrong capabilities were denied, auth and parser errors (400/413/415) were readable from the allowed origin,
and an unconfigured origin was blocked. Final subscriber permits and provider
request count were zero. These were synthetic durable event fixtures with the
inference queue deliberately paused, proving transport only. Genuine provider and
semantic-model evidence is recorded separately below.

A second absent owned database passed all 81 historical/current migrations, the
new additive migration's down/up path, capability ownership, durable cancellation
replay and orphan-accounting repair. It contained no provider credential or real
provider request. Short-lived detail pruning drains dependent events before
parent deletion; scoped continuation jobs drain additional bounded batches.

The native HTTP boundary projects telemetry before emission and contains parser,
router and closed-wire errors before Phoenix can capture a raw connection. The
pinned Bandit 1.13.1 and ThousandIsland 1.6.0 runtime projections each adapt only
their telemetry emitter. Upstream/package/per-file hashes, licenses and exact
changes are in [Bandit provenance](../vendor/bandit.provenance.json) and
[ThousandIsland provenance](../vendor/thousand_island.provenance.json). HTTP/1,
HTTP/2, malformed/oversized body and exception fixtures preserve wire behavior
while excluding raw connections, headers, bytes and errors. These adaptations
complement the provider/Finch/BeamWeaver privacy seams and Logger filter.

For later manual QA, use the persistent private environment and scoped bootstrap
handoff described above. Keep capabilities out of URLs/logs and use header-capable
fetch streaming. An unprovisioned provider returns bounded unavailable; setup is
never implicit. A new frontend plan starts with the
[v2 contract](ecommerce-integration-contract.md#v2-chat-http-contract), domain map
and same-service owner intake. It owns admin CRUD/auth presentation, embedding,
bubble/iframe design and adopting or retiring the frozen browser inputs.

## Live provider and local model acceptance

The full synthetic live matrix passed on 2026-10-26 through the actual v2 HTTP/SSE
contract and durable native execution path. Its evidence is bounded to this local
setup; it does not establish deployment or a replacement browser interface.
The run verified two concurrent OAuth turns using selected and provider-reported
`gpt-6.1-sol`, both read-only product tools and exact catalog/null/false facts;
a real native summary retained the latest correction. One forced normal refresh
persisted the latest encrypted generation. Actual OAuth streaming cancellation
left exactly one cancelled terminal and no accepted late assistant reply.
An injected primary failure made one genuine OpenRouter answer when enabled and
zero paid wires when disabled. Wrong tenant/session/key and invalid origin denied
access and mutation with zero inference. Quota windows/reset remain unavailable.
Pinned MiniLM produced three real 384-dimensional chunks and vector/hybrid query
retrieval; public lexical search kept query embeddings disabled.

Across attempts, the immutable acceptance ledger records two paid requests,
US$0.0000983 provider-reported total, US$0.20 cumulative conservative commitments,
zero unresolved charges and a US$1.00 cap. OAuth cost is unknown, not zero.
Preserve those rows, the latest encrypted OAuth state and private recovery keys;
older pre-refresh backups cannot restore current rotating authority.

Chromium 151 independently verified the final HTTP transport using synthetic durable
events with all background queues paused: graceful EOF at 29.2 seconds left the turn
running, cursor reconnect replayed without regeneration, and explicit cancellation
produced one terminal. Origin/capability denials and readable auth/parser errors
(400/415/413) passed. The check added zero provider requests and ended with zero
subscriber permits; its owned browser/listeners were closed. This transport fixture
is separate from the genuine provider matrix above.

Six-sprint offline acceptance passed 510 tests and all six quality gates, including
Dialyzer with zero errors, skipped warnings or unused filters. The production
warnings-as-errors compile and local release packaging passed without starting
inference. A fresh owned database applied all 83 migrations, rolled back and
reapplied the newest two, then passed capability isolation, durable cancellation
replay and orphan accounting with zero real provider requests. All 96 protected
input hashes, 76 historical migration files and 50 frozen frontend files remain
unchanged; all 891 vendored file hashes match their provenance. Thirteen inherited
whitespace locations remain in four files identical to pinned upstream bytes;
first-party whitespace checks pass.

Use only an owned synthetic bootstrap tenant, a verified encrypted OAuth primary and
an encrypted OpenRouter fallback matching the pinned model below. Load the persistent
private environment before starting Mix; never put credentials in arguments or URLs.

```sh
mix assistant.verify_live --tenant-public-id <public-id> --primary oauth --fallback openrouter --openrouter-budget-usd 1.00 --acceptance-id <stable-id> --handoff /private/owned-directory/qa-handoff.json
```

The task starts a loopback endpoint (default `http://127.0.0.1:4107`), verifies the
private widget handoff, pauses its native chat queue and verifies restricted logging.
It owns and cleans up its durable turns, including task-admission failure. `--case`
can select `semantic`, `refresh`, `oauth`, `summary`, `fallback`, `cancel`, `boundaries`
or `quota`; a subset never proves the matrix. Ordinary offline tests exclude `:live`.

Reuse the same acceptance ID and tenant on every retry/process. The pinned model is
`qwen/qwen3-30b-a3b-instruct-2507`, route `nebius/fp8`, provider fallback disabled,
required parameters and maximum prices US$0.10/0.30 per million input/output tokens.
The [official endpoint](https://openrouter.ai/api/v1/models/qwen/qwen3-30b-a3b-instruct-2507/endpoints)
sets the verified ceilings used to reserve US$0.10 per actual paid wire. Reservations
are cumulative, never refunded, and at most US$1.00. Unknown cost retains its commitment
and blocks further paid requests. Real summary/overflow/fallback dispatches use the
same guard; there are no automatic top-ups or hidden inference retries. Policy hashes
use deterministic encoding on pinned OTP28. Preserve the ledger across pruning/recovery.

This acceptance tenant stays fenced after the task exits. Its ordinary workers snooze
before claim; use the trusted opt-in runner for its inference. Deleting its ledger
would lose cumulative spending authority. Normal tenants use the ordinary worker path.
Fallback returns to its original enabled state after the task; initial setup is disabled.

For local semantic acceptance, explicitly set `RAG_EMBEDDING_PROVIDER=bumblebee`,
`RAG_BUMBLEBEE_ENABLED=true`, model `sentence-transformers/all-MiniLM-L6-v2`,
`RAG_BUMBLEBEE_REVISION=1110a243fdf4706b3f48f1d95db1a4f5529b4d41`, and an owned
`RAG_BUMBLEBEE_CACHE_DIR`. After fetching this revision, `RAG_BUMBLEBEE_OFFLINE=true`
uses the recorded cache. Keep cache file hashes/revision privately beside reusable QA
resources. The explicit runner allows a 180-second cold warmup/query check; ordinary
embedding/provider deadlines remain bounded. It requires real serving, 384-dimensional
vectors, owned ready chunks and actual vector/hybrid retrieval. Lexical public search
continues with query embeddings and LLM calls disabled.

This AMD workstation uses `TENSORFLOW_USE_CUSTOM_CONTRACTION_KERNEL=false` to select
the Eigen contraction kernel: native debugging found a oneDNN/Xbyak CPUID cache-discovery
division fault. The pinned model produced real 384-dimensional vectors offline after
that environment repair. Model/compiler/dependency pins are preserved. This small
synthetic check is not a retrieval-quality or performance benchmark.

OpenAI API-key live proof needs a private key and a separately explicit paid budget;
its present evidence is isolated native HTTP fixtures. Quota/reset is explicitly
unavailable on the selected transport. No credit reset is exercised.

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
issuance. Rebuildable catalog is distinct from irreplaceable provider/account/
audit state. Application image/Git rollback cannot reverse database migration.
Retired workflow artifacts do not provide a recovery execution path. Stop new
intake and owned producers before a matched source/database restore; preserve
accepted outcomes and never replay potentially billed turns automatically.
Bootstrap is explicit and nondestructive, with no startup activation.

Git integration preserves both the completed headless refactor and the superseded
alternate runtime in history. The executable tree uses the backend's 83-migration
chain; the other branch's 21 runtime/admin/MCP migrations are not combined with it.
No historical migration in the selected chain is rewritten. A database created
by the alternate runtime has no automatic upgrade path to this backend: keep its
matched code, database and credentials unchanged until a separately reviewed
transition is authorized. Git publication alone does not authorize migration,
reset, credential import or data deletion.

No staging or production VPS is currently defined. Future deployment needs its
own infrastructure/domain/TLS, environment-specific secrets, matched backups,
release/DB rollback, scoped smoke/observation and authorization. Old phase host
addresses, model experiments and staging receipts do not establish current
readiness. A new frontend, retrieval redesign, commerce writes and production deployment remain
separate future work.
