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
in `.dialyzer_ignore.exs` cover seven source-located Elixir1.19/OTP28 Ecto/MapSet opacity findings;
`list_unused_filters: true` rejects stale filters. Reassess them on toolchain/code
changes rather than broadening suppression.

Native and Docker builder versions are Elixir 1.19.6/OTP 28.5.0.8. The builder
and runner retain Debian bookworm (`bookworm-20261020-slim`). The matching image
with OTP 28.5 was unavailable; the published patch release is pinned consistently.

`mix setup` creates/migrates the selected dev DB, seeds model catalog and builds
assets. `mix test` creates/migrates its test DB. `mix ecto.reset` drops data:
never use it against preserved data. For isolated checks, choose a unique absent
`MIX_TEST_PARTITION`; the DB is `agentic_assistant_platform_ve_test<SUFFIX>`.
Development `PGDATABASE` does not select test DB. Supply PG credentials privately.

Compile/build required test assets once when missing (`MIX_ENV=test mix assets.build`).
Assets use npm-managed Tailwind and esbuild aliases. Do not disable optimization
or add alternate widget bundles as a runtime workaround.

## Provider transport boundary

`Providers.Model` implements BeamWeaver 1.0.0's native ChatModel contract through
ReqLLM 1.29.0. This seam is not yet adopted by the active assistant runtime.
Models contain tenant/connection references; a trusted per-call resolver supplies
credentials after ownership checks. ReqLLM dotenv loading is disabled. Invocation
and streaming explicitly disable library retries and use a finite total timeout.
Application admission, fallback, durable accounting and the tool loop belong above
this transport and must be verified before adoption.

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
them. Raw BeamWeaver tracing is rejected by the model facade; the future agent
entrypoint must also reject tracing configuration and inherited context before
its middleware can capture messages. A Noop exporter still activates raw capture.
OAuth's Codex adapter strips output-token limits: callers must bound stream size,
deadlines and persistence, including summary calls, and measure live behavior.
Provider quota/reset support remains unverified; report unknown/unavailable until
a supported route is demonstrated. Offline fixtures do not prove live OAuth,
refresh, provider spending or inference quality.

## Project agent and visual review checks

Project roles and skill routing live in [AGENTS.md](../AGENTS.md#specialists-and-committed-guidance).
Use `ve_phoenix_researcher` for domain evidence, `ve_widget_typescript` for widget
runtime concerns, `ve_web_ui_ux` for visual direction/UX, and
`ve_platform_reviewer` for independent review of any assigned helper output and
the main implementation. Main owns all writes and runs at most two read-only
helpers concurrently. Global generic roles remain separate; task labels alone
do not select the profile.

After profile changes, use a fresh native client/thread and verify discovery from
both the Git root and a nested directory such as `assets/`. Each profile resolves
`git rev-parse --show-toplevel` before reading project-relative documents/skills.
Record native role/model/effort metadata and actual committed SKILL.md reads;
exercise both frontend specialists from nested cwd. Config parsing, a helper's
self-report or a daemon-wide agent list cannot replace this evidence. A missing
role or stale tool roster needs a fresh supported client/reload, not a silent
generic-role substitution. Provider and permissions remain inherited.

For an authorized visual change:

1. UI/UX proposes coherent directions/references and explains the human task,
   typography, palette, hierarchy, composition and motion tradeoffs. Main resolves
   required design choices and creates mockups/code; technical correctness and
   aesthetic quality both matter.
2. Main runs the applicable native checks, then captures the real local UI using
   existing Playwright and safe fixture data. Select relevant desktop/tablet/phone
   and loading/empty/error states; compare before/after when available. Save images
   outside Git in private task storage. Playwright's normal failure-only screenshots
   do not supply deliberate successful captures; confirm page/assets are ready.
3. UI/UX and reviewer independently open relevant files with native `view_image`,
   naming each image actually inspected and its viewport/state. Findings cite
   visible observations and distinguish aesthetic judgment from observed usability.
   Image filenames, summaries and passing tests do not prove image inspection.
4. Main reconciles findings, makes changes and reruns invalidated checks/captures.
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
   install snippet and supported workflow readiness. Search success is not chat
   readiness. Raw keys are shown once; rotate/revoke through owned admin controls.

Bounded retrieval inspection:

```sh
mix rag.reindex_chunks --tenant-public-id <tenant-public-id> --dry-run
mix openrouter.benchmark --dry-run --limit 1
mix llm.strict_schema_report --chat-session-public-id <chat-session-public-id>
```

Omitting reindex `--dry-run` enqueues mutation of derived state. Live provider
benchmarks and Bumblebee/model downloads require separate explicit scope/cost
choices; keep fake/local providers for compatibility checks. Durable work belongs
in Oban; inspect only scoped owned jobs and retry reasons. Pruning is split across
chat/memory/snapshot/usage/trace/integration workers; inspect each policy/backlog,
not one imagined universal deletion task. Retention defaults are in the contract.

## Workflow operations

These task names retain historical Phase69 naming; default workflow commands
scope to staging and refuse production. A local command does not authorize remote
access or prove that staging infrastructure exists.

```sh
mix agentic_assistant_platform_ve.phase69.default_workflow --tenant-public-id <tenant-public-id> --verify-only
mix agentic_assistant_platform_ve.phase69.default_ready --tenant-public-id <tenant-public-id>
mix agentic_assistant_platform_ve.phase69.default_observe --tenant-public-id <tenant-public-id>
```

Read the task's `@moduledoc`/options and verify target DB, owner, assistant,
environment, rollout, version/evidence hashes first. `default_workflow` without
`--verify-only` can provision; `--activate`/`--disable` mutate state. Readiness
`--seal` and observation `--audit` also mutate evidence. Do not execute these as
read-only inspection. Kill/revoke/compatible-version reassignment is controlled
recovery, preserving history; static fallback is retired. The full authority and
readiness requirements are in [workflows](workflows.md).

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
issuance. Rebuildable catalog is distinct from irreplaceable workflow/account/
audit state. Application image/Git rollback cannot reverse database migration.

For workflow recovery verify target hashes, disable/revoke when needed and
reassign only a compatible known-good immutable version. Preserve kill switch,
evidence/version history and bounded unavailable behavior. Bootstrap is explicit,
idempotent and nondestructive; it is not a reset or startup activation.

No staging or production VPS is currently defined. Future deployment needs its
own infrastructure/domain/TLS, environment-specific secrets, matched backups,
release/DB rollback, scoped smoke/observation and authorization. Old phase host
addresses, model experiments and staging receipts do not establish current
readiness. Production/organization adoption and RAG/LLM/widget redesign remain
separate future work.
