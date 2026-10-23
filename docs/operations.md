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
in `.dialyzer_ignore.exs` retain seven source-located Ecto.Multi opacity findings
under Elixir1.19.6/OTP28.5.0.8; eleven obsolete filters were removed after the
upgrade. `list_unused_filters: true` rejects stale filters. Reassess them on toolchain/code
changes rather than broadening suppression.

`mix setup` creates/migrates the selected dev DB, seeds model catalog and builds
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
Select the tenant/organization, connect, refresh status and discover exact account
models. Unsupported tools/reasoning/context metadata fails closed. Model selection
and account connection remain pending until a completed inference is verified.
No account has been connected for live proof in this refactor yet; later sprints
may proceed under the user's explicit amendment while those connections stay
disabled. A Plus login alone does not establish hosted commercial eligibility.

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
  Shared durable scheduling and fencing belong to the next runtime increment.
- Native production assets/release, the pinned Docker build and TypeScript passed.
  Chromium desktop, 390px mobile and keyboard checks passed over native HTTPS,
  including model denial, disconnect and secret-free remount. Outbound certificate
  verification remained enabled; no remote service was deployed.
- Live OAuth inference remains pending and unverified connections stay disabled.
  The legacy chat runtime remains active until its owning cutover increment.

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
`mix test test/agentic_assistant_platform_ve/agent_runtime/cluster_recovery_test.exs test/agentic_assistant_platform_ve/agent_runtime/inference/financial_concurrency_test.exs --include agent_cluster`.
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
errors. These checks use synthetic fixtures; live OAuth remains pending.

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
