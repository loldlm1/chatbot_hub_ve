# Plan: Phase 18 Usage, Retention, And Observability

**Generated**: 2026-05-14
**Estimated Complexity**: High
**Status**: Complete - Archived

## Overview

Phase 18 makes `chatbot_hub_ve` operable before production traffic. It keeps one
compact phase plan with ordered internal sprints instead of split `18a`, `18b`,
or `18c` plan files.

The immediate staging issue is that the synced catalog appears to have been
indexed with the deterministic `local:hash-v1` embedding model even though
staging is intended to run the local semantic Bumblebee/Nx/EXLA provider. That
must be understood before spending scarce OpenRouter Free model requests on real
LLM QA. Otherwise weak answers are ambiguous: they could be caused by the LLM,
the prompt, retrieval, stale chunks, embedding fallback, live facts, or session
state.

The phase sequence is:

1. Prove staging semantic RAG readiness.
2. Run a deliberately capped live OpenRouter Free-model QA smoke.
3. Add durable tenant usage events and daily rollups.
4. Enforce retention and pruning jobs.
5. Add security-safe telemetry and Sentry reporting.
6. Improve admin operations views and runbooks so operators can inspect tenant
   health without exposing secrets, prompts, or raw customer messages.

Tenant-specific niche assistant profiles are intentionally not part of Phase 18.
They should become the natural Phase 19 after the live LLM path is measurable
and operationally safe.

## Implementation Summary

The local implementation adds the Phase 18 operational foundation:

- Tenant-scoped usage events and daily rollups.
- Safe usage emission from chat messages, LLM attempts, RAG traces, and inbound
  integration events.
- Oban workers and schedules for rollups, chat retention, usage pruning, RAG
  trace pruning, and integration event pruning.
- Semantic RAG health reporting for the configured embedding runtime and indexed
  chunk distribution.
- An explicit staging live LLM QA guard with a disabled-by-default OpenRouter
  Free-model path and a small daily attempt cap.
- Release-safe operator helpers for semantic RAG gating and live LLM smoke
  checks.
- Security-safe telemetry helpers and Sentry scrubbing.
- Admin dashboard, tenant activity, and RAG screens with usage, retention, and
  embedding health summaries.

Deferred external signoff item:

- Enable Sentry event sending only in production, where the production DSN and
  scrubber verification belong. Staging intentionally remains without Sentry
  delivery credentials.

## Staging Verification Audit - 2026-05-14

- PASS: Committed local Phase 18 implementation as `5104fec` with usage
  rollups, retention workers, telemetry/Sentry scrubbing, semantic RAG health,
  capped live LLM smoke helpers, admin operations UI, and documentation.
- PASS: Deployed `5104fec` to staging after `kamal app stop -d staging`; the
  first deploy built and pushed the release image, booted the web container, and
  passed container health.
- PASS: Ran the Phase 18 migration on staging. Migration
  `20260514131046_create_usage_events_and_daily_rollups` created
  `usage_events` and `usage_daily_rollups`.
- PASS: Identified the semantic RAG blocker: staging runtime selected
  `:bumblebee`, but embedding model resolution still used `local:hash-v1`.
- PASS: Applied and committed fix `838d75c`, making Bumblebee model resolution
  and RAG cache keys use the configured Bumblebee `model_id` unless explicitly
  overridden.
- PASS: Redeployed `838d75c` after `kamal app stop -d staging`; staging health
  endpoint returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Verified staging embedding runtime with a port-safe release eval:
  provider `:bumblebee`, model
  `sentence-transformers/all-MiniLM-L6-v2`, dimensions `384`, Bumblebee
  enabled, semantic expected, and serving running.
- PASS: Reindexed staging tenant `ten_g6PuNsp2Cjaz4cpT`. Final index summary:
  `active_local_hash_chunks=0`, `active_pending_chunks=0`,
  `active_failed_chunks=0`, `ready_chunks=378`,
  `chunks_by_model=sentence-transformers/all-MiniLM-L6-v2:378`,
  `semantic_ready=true`.
- PASS: Cancelled two stale duplicate embedding jobs after their affected
  chunks were repaired inline. Final Oban summary had no executing embedding
  jobs; embedding queue showed `502` completed and `2` cancelled.
- PASS: Live LLM smoke dry-run passed with `planned_attempts=3` for origin
  `http://82.39.186.26:34159`.
- PASS: Real OpenRouter Free-model smoke ran against staging with
  `openrouter_api_key_present=true`, `optional_models=[]`, zero max price, and
  semantic RAG ready. Successful attempts:
  `openai/gpt-oss-20b:free` attempt `62` (`1478` input tokens, `294` output
  tokens, `22347ms`), `google/gemma-4-26b-a4b-it:free` attempt `64` (`1527`
  input tokens, `244` output tokens, `6110ms`), and
  `openai/gpt-oss-120b:free` attempt `65` (`1478` input tokens, `217` output
  tokens, `14551ms`).
- NOTE: The initial live probes exposed and fixed two request-shape/config
  issues before content was returned: internal provider routing was leaking into
  OpenRouter's `provider` object, and strict provider routing excluded the Free
  endpoints. A follow-up `openai/gpt-oss-20b:free` back-to-back run then hit a
  retryable OpenRouter `429`, so the final three-model verification used one
  live request per model to preserve quota. Final daily OpenRouter attempts for
  the tenant: `6`.
- PASS: Daily usage rollup worker returned `:ok` on staging.
- PASS: Chat retention worker dry-run returned `:ok` on staging.
- PASS: Usage event prune worker dry-run returned `:ok` on staging.
- PASS: RAG retrieval trace prune worker dry-run returned `:ok` on staging.
- PASS: Integration event prune worker dry-run returned `:ok` on staging.
- DEFERRED: Sentry event sending remains disabled because no staging DSN is
  configured. Scrubbing code is deployed and tested locally.
- LOCAL PASS: Added Task 8.4 tenant-scoped widget LLM mode controls. Widget
  settings now default to fake/demo responses, allow only approved OpenRouter
  Free models when live mode is selected, pass server-side live `llm_opts` to
  public widget message and stream endpoints, and keep model/mode settings out
  of public widget config. Staging deployment and manual widget QA remain
  pending.
- LOCAL PASS: `mix precommit` passed with `285 tests, 0 failures`.
- LOCAL PASS: Compact local browser smoke rendered the authenticated tenant
  widget controls and confirmed the admin HTML does not expose OpenRouter key
  names or test key values.
- PASS: Committed Task 8.4 as `f81026b` and deployed it to staging after
  `kamal app stop -d staging`. The new container reported healthy and
  migration `20260514190129_add_live_llm_settings_to_widget_settings` ran
  successfully.
- PASS: Staging runtime on `f81026b` has `OPENROUTER_API_KEY` present through
  server-side env, `RuntimeConfig.config/0` resolves only the three OpenRouter
  Free model IDs, `optional_models=[]`, and zero max prompt/completion price.
- PASS: Staging tenant `ten_g6PuNsp2Cjaz4cpT` defaulted back to widget
  `llm_mode=fake` after verification. A live widget-toggle verification first
  hit a safe OpenRouter `rate_limited` error on attempt `66`, then succeeded on
  `openai/gpt-oss-120b:free` attempt `67` with `1468` input tokens, `69`
  output tokens, and `4620ms` latency. No assistant content, prompts, provider
  payloads, or credentials were printed.
- NOTE: Final app-recorded daily OpenRouter attempts for the staging tenant
  after verification: `8`. This counter includes prior failed/probe attempts,
  not only successful answers.
- LOCAL PASS: Added Task 8.5 live widget answer hardening after manual GPT OSS
  20B QA exposed raw Markdown formatting, misleading degraded-stream copy, and
  stale `started` stream attempts. The prompt now requires plain text without
  visible citation keys, the widget labels non-stream fallback as a completed
  fallback response, product cards are hidden when the assistant clearly says
  no catalog match is suitable, and interrupted streams are marked failed with
  safe `stream_aborted` metadata instead of remaining `started`.
- LOCAL PASS: Focused hardening verification passed:
  `mix test test/chatbot_hub_ve/chat_stream_response_test.exs`,
  `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`,
  `mix test test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`,
  `mix test test/chatbot_hub_ve/llm/provider_test.exs test/chatbot_hub_ve/llm/attempts_test.exs`,
  and `node --check assets/js/widget_frame.js`.
- LOCAL PASS: `mix precommit` passed with `286 tests, 0 failures` after making
  the Bumblebee embedding provider test non-async because it mutates global RAG
  application config.
- LOCAL PASS: Compact Playwright smoke against the local widget preview frame
  passed on a `390x720` viewport with `3` preview product cards and no legacy
  `Modo seguro` copy. No live LLM request was made.
- PASS: Committed Task 8.5 base hardening as `6af066e` and deployed it to
  staging after `kamal app stop -d staging`. Staging reported healthy on
  version `6af066ea25c39c7b476db87e7e8e2d8a9d071343`, semantic RAG was ready,
  the tenant was in `live_openrouter`, and the daily OpenRouter attempt count
  was `0` before the batch.
- PASS: Ran a 20-attempt live OpenRouter Free-model QA batch for Task 8.5 using
  safe prompt IDs and safe response metrics only. `openai/gpt-oss-20b:free`
  succeeded on attempts `77` through `86`; `google/gemma-4-26b-a4b-it:free`
  returned retryable `rate_limited` failures on attempts `87` through `96`.
  GPT OSS 20B had `0` visible citation flags, `0` too-long flags, and `1`
  Markdown flag on attempt `85`. Final app-recorded daily OpenRouter attempts
  after the batch: `21`.
- LOCAL PASS: Added a follow-up server-side assistant output cleanup after the
  attempt `85` Markdown flag. Assistant responses now strip common Markdown
  decoration and visible `[P#]` citation keys before storage/rendering, giving
  the widget a deterministic fallback when weaker models ignore the prompt
  format contract.
- LOCAL PASS: `mix precommit` passed with `287 tests, 0 failures` after the
  server-side cleanup test was added.
- PASS: Committed the server-side cleanup as `a2ff9db` and deployed it to
  staging after `kamal app stop -d staging`. Staging reported healthy on
  version `a2ff9db8a26297a3e87ae4127407c35f3008d75c`.
- PASS: Ran a targeted 3-attempt GPT OSS 20B cleanup check after deployment.
  Attempts `97` and `98` succeeded with `0` Markdown flags and `0` visible
  citation flags. Attempt `99` returned retryable OpenRouter `rate_limited`.
  Final app-recorded daily OpenRouter attempts after all Phase 18 Task 8.5 live
  QA: `24`.

## Phase Closure Audit - 2026-05-15

- PASS: Tenant widget live/fake response controls shipped, were deployed to
  staging, and were verified against explicit OpenRouter Free models only.
- PASS: Follow-up live-widget hardening shipped for interrupted streams,
  plain-text output enforcement, visible citation cleanup, honest degraded
  fallback copy, and recommendation-card suppression when no suitable catalog
  match exists.
- PASS: Staging live QA established that the widget can answer through the real
  LLM path while retaining fake/demo as the default mode for routine smoke and
  controlled demos.
- PASS: Staging assistant-output cleanup verification completed after the live
  QA iteration, and audit notes captured the live attempts without exposing raw
  prompts, assistant content, provider payloads, or credentials.
- PASS: `mix precommit` passed after the final Phase 18 hardening work with
  `287 tests, 0 failures`.
- DEFERRED BY DESIGN: Sentry delivery remains production-only because staging
  intentionally has no DSN. Scrubbing code is present and covered locally.
- NEXT PHASE: Tenant-specific assistant expertise, production-like runtime
  profiles, reasoning-enabled QA, and the real read-only tool loop move to
  Phase 19 because they change assistant behavior architecture rather than
  Phase 18 operational readiness.

## Clarified Decisions

- Keep Phase 18 as a single document with internal sprints.
- Keep the default staging widget path on fake/demo responses unless a live LLM
  QA run is explicitly requested.
- Use only OpenRouter Free models for staging live LLM QA.
- Treat the current free-tier OpenRouter budget as scarce. Default planning
  assumption: cap automated live smoke to 3 requests and reserve 5 to 10
  requests for manual QA unless the operator changes the cap before execution.
- Stop live LLM smoke on the first provider auth, rate-limit, timeout, or
  configuration failure instead of retrying through the daily quota.
- Fix or explicitly classify the Bumblebee/EXLA staging embedding issue before
  live LLM QA.
- Reindex staging chunks after the embedding provider is corrected because rows
  already written with `local:hash-v1` will not become semantic vectors by
  configuration alone.
- Usage and observability may store tenant IDs, public IDs, counts, token
  counts, cost estimates, statuses, latency, provider/model names, and safe
  error categories.
- Usage and observability must not store raw prompts, raw provider payloads, raw
  customer messages, widget tokens, integration tokens, admin tokens, provider
  keys, e-commerce credentials, session tokens, or unredacted transcripts.
- No cart, checkout, order mutation, product mutation, or support handoff
  behavior is added in this phase.

## External Reference Notes

- Oban supports recurring jobs through `Oban.Plugins.Cron` and already supports
  old job cleanup with `Oban.Plugins.Pruner`, which fits daily rollups and
  retention/pruning workers.
- Sentry for Elixir supports `before_send` and request body scrubbing hooks,
  which are required before enabling staging error reports.
- OpenRouter Free models avoid paid-credit consumption, but still consume
  request quota. Before implementation, re-check the current official
  OpenRouter Free-model quota and model availability because those limits can
  change.

## Planning References

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/llm-provider-evaluation.md`
- `docs/deployment/staging-runbook.md`
- `docs/next-integration-roadmap.md`
- `docs/archive/phase-10-chunked-rag-and-local-semantic-embeddings-plan.md`
- `docs/archive/phase-17-widget-diagnostics-mobile-ux-and-staging-recovery-plan.md`
- Current RAG and embedding runtime:
  - `config/config.exs`
  - `config/runtime.exs`
  - `config/deploy.yml`
  - `lib/chatbot_hub_ve/rag/embeddings.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/serving.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/providers/bumblebee.ex`
  - `lib/chatbot_hub_ve/rag/workers/product_chunk_index_worker.ex`
  - `lib/chatbot_hub_ve_web/live/admin/rag_live/index.ex`
- Current LLM and usage-adjacent runtime:
  - `lib/chatbot_hub_ve/llm.ex`
  - `lib/chatbot_hub_ve/llm/router.ex`
  - `lib/chatbot_hub_ve/llm/attempt.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/llm/budget_policy.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/message.ex`
  - `lib/chatbot_hub_ve/chat/session.ex`
  - `lib/chatbot_hub_ve/rag/retrieval_trace.ex`
- Current operations and admin surfaces:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/dashboard_live.ex`
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/jobs_live/index.ex`
  - `lib/chatbot_hub_ve_web/telemetry.ex`
  - `lib/chatbot_hub_ve_web/router.ex`

## Prerequisites

- Phase 16 and Phase 17 are complete and archived.
- Staging Hub remains reachable at `http://82.39.186.26:34160/`.
- Staging storefront remains reachable at `http://82.39.186.26:34159/`.
- The staging tenant has a synced catalog from the staging e-commerce app.
- The staging widget token/origin setup can fetch widget config successfully.
- An operator can deploy Hub staging and run release eval, Oban, and safe SQL
  inspection commands.
- OpenRouter API key is available only in server-side staging secrets when live
  QA is intentionally enabled.
- Sentry DSN is optional for the first implementation pass, but the scrubber and
  config path should exist before sending staging events.

## Sprint 1: Staging Semantic RAG Readiness

**Goal**: Confirm why staging indexed with `local:hash-v1`, make the intended
Bumblebee/Nx/EXLA provider observable, and reindex staging chunks with the
semantic model before live LLM QA.

**Demo/Validation**:

- Staging reports `embedding_provider: :bumblebee` and Bumblebee enabled when
  the deployment is intended to use semantic embeddings.
- The Bumblebee serving process is running or the failure reason is visible and
  safe.
- A small embedding benchmark or one-product reindex writes chunks with the
  Bumblebee model ID.
- Tenant RAG admin shows active chunks by model, dimensions, pending count, and
  failed count without leaking product credentials or raw user messages.

### Task 1.1: Audit Staging Embedding Runtime

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - `config/deploy.yml`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document and verify the exact runtime path from deployment
  environment variables to `Application.get_env(:chatbot_hub_ve, :rag)`,
  `ChatbotHubVe.RAG.Embeddings.Serving.children/0`, and the resulting
  `Nx.Serving` process.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Staging runbook includes a redaction-safe release eval command that prints
    embedding provider, configured model ID, dimensions, Bumblebee enabled flag,
    and serving process presence.
  - The command does not print secrets, product content, prompts, customer
    messages, or token values.
  - The plan distinguishes three outcomes:
    - staging misconfiguration,
    - model download/load/compile failure,
    - intentional fallback to `LocalHash`.
- **Validation**:
  - Local code review against `config/runtime.exs`.
  - Staging release eval after deploy.
  - Staging log review for Bumblebee load/compile errors.

### Task 1.2: Add Safe Embedding Health Summary

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/rag_live/index.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/catalog_rag_jobs_live_test.exs`
- **Description**: Extend the existing RAG admin summary with safe embedding
  runtime and index health indicators.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Summary reports configured provider, configured model ID, dimensions,
    Bumblebee enabled state, serving status when inspectable, chunk counts by
    model, chunk counts by status, and recent failed chunk errors.
  - Viewer operators can inspect the summary.
  - Only owner/admin operators can enqueue reindex actions.
  - No raw product payloads, prompts, customer messages, tokens, or credentials
    are included in assigns or rendered HTML.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/catalog_rag_jobs_live_test.exs`

### Task 1.3: Repair Bumblebee/EXLA Staging Configuration

- **Location**:
  - `config/deploy.yml`
  - `config/runtime.exs`
  - `lib/chatbot_hub_ve/rag/embeddings/serving.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Fix the specific cause of staging falling back to
  `local:hash-v1` or failing to start semantic embedding serving.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - If the issue is missing env propagation, staging deploy config passes
    `RAG_EMBEDDING_PROVIDER=bumblebee` and `RAG_BUMBLEBEE_ENABLED=true`.
  - If the issue is model incompatibility, the plan chooses a documented
    384-dimensional fallback model supported by Bumblebee rather than changing
    vector dimensions casually.
  - If the issue is resource pressure, the runbook documents memory/disk
    requirements and the live LLM QA gate remains blocked until semantic
    embedding is stable or explicitly waived.
  - Startup failures are safe and do not expose model cache paths containing
    secrets or any credential values.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/embeddings/providers/bumblebee_test.exs`
  - `mix compile --warnings-as-errors`
  - Staging deploy and boot log review.

### Task 1.4: Reindex Staging Tenant Chunks

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/rag_live/index.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve/rag/workers/product_chunk_index_worker.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Reindex active staging catalog chunks after the semantic
  provider is confirmed.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Reindex operation is tenant-scoped.
  - Reindex action enqueues known Oban jobs only.
  - Existing `local:hash-v1` chunks are rebuilt or superseded for active staging
    products.
  - RAG admin reports active chunk counts for the Bumblebee model ID and no
    unexpected failed chunks.
  - Reindex action is audited without product payloads or secrets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/workers/product_chunk_index_worker_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/catalog_rag_jobs_live_test.exs`
  - Staging RAG admin review.

### Task 1.5: Add Semantic RAG Gate To Staging QA

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - optional `.qa/web/tests/staging-rag-health.spec.mjs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a compact staging gate that checks RAG health before any
  live OpenRouter request is attempted.
- **Dependencies**: Tasks 1.2 through 1.4.
- **Acceptance Criteria**:
  - Gate fails if the staging tenant has active chunks only on `local:hash-v1`
    while semantic embeddings are expected.
  - Gate fails if active chunks have pending or failed embeddings above a small
    threshold.
  - Gate output is compact and contains no raw product content, customer
    messages, prompts, tokens, or credentials.
- **Validation**:
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34159 HUB_URL=http://82.39.186.26:34160 npm test`

## Sprint 2: Capped Live OpenRouter Free-Model QA

**Goal**: Prove the real LLM path in staging with a tiny, intentional number of
OpenRouter Free-model requests after semantic RAG is healthy.

**Demo/Validation**:

- Default widget smoke still uses fake/demo responses.
- A separate live QA command or runbook path enables OpenRouter intentionally.
- Automated live QA uses at most the configured small cap.
- Manual QA reserve remains available after the automated smoke.
- LLM attempts store safe provider/model/status/token/cost/error metadata only.

### Task 2.1: Add Staging Live LLM Mode Documentation

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
  - `config/runtime.exs`
  - `config/deploy.yml`
- **Description**: Document how staging switches from fake provider to
  OpenRouter Free-model live QA without making live calls the default smoke
  path.
- **Dependencies**: Sprint 1 complete.
- **Acceptance Criteria**:
  - Runbook states fake/demo is the default staging widget QA path.
  - Runbook states live OpenRouter QA is opt-in and budget-capped.
  - Runbook requires Free models only for staging QA.
  - Runbook requires the operator to verify current OpenRouter Free-model quota
    before execution.
  - `OPENROUTER_API_KEY` remains server-only and is never rendered to browser or
    admin pages.
- **Validation**:
  - Documentation review against `docs/security.md`.

### Task 2.2: Add Live LLM QA Budget Guard

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - `lib/chatbot_hub_ve/llm/budget_policy.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `test/chatbot_hub_ve/llm/budget_policy_test.exs`
  - `test/chatbot_hub_ve/llm/attempts_test.exs`
- **Description**: Add a staging-oriented live QA cap that limits real provider
  attempts independently of normal cost budgets.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Live QA cap can be configured by environment.
  - Default automated cap is 3 attempts unless overridden.
  - Cap counts started attempts, not only successful completions.
  - Failed provider auth, rate limit, timeout, and malformed response attempts
    count toward the cap.
  - Budget errors are safe public errors in widget responses.
  - Tests do not call OpenRouter.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/budget_policy_test.exs`
  - `mix test test/chatbot_hub_ve/llm/attempts_test.exs`

### Task 2.3: Create Deterministic Live LLM Smoke Flow

- **Location**:
  - `lib/mix/tasks/llm.staging_smoke.ex`
  - `test/mix/tasks/llm_staging_smoke_test.exs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a manual/operator smoke task or documented command set
  that exercises exactly the intended live QA prompts through the existing
  tenant/widget/chat path.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Smoke includes one product-grounded question.
  - Smoke includes one follow-up question proving bounded session context.
  - Smoke includes one read-only boundary question asking for cart/order
    mutation, which the assistant must refuse safely.
  - Smoke stops on first auth, rate-limit, timeout, provider unavailable, or
    semantic RAG gate failure.
  - Smoke output reports pass/fail, provider, actual model, attempt IDs, token
    counts, latency, and safe error type only.
  - Smoke output does not print prompts, raw user messages, raw assistant
    content, provider payloads, API keys, tokens, or credentials.
- **Validation**:
  - Unit test with fake provider.
  - One staging live smoke when explicitly approved by operator.

### Task 2.4: Record Safe Live QA Results

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/archive/phase-18-usage-retention-observability-and-live-llm-readiness-plan.md`
  - optional `docs/deployment/staging-live-llm-qa-notes.md`
- **Description**: Record the live QA outcome in a way that future operators can
  audit without storing secrets or transcripts.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Notes include date, staging Hub version, storefront version when known,
    tenant public ID, attempt count, provider, actual model IDs, pass/fail
    categories, and remaining known risks.
  - Notes do not include raw prompts, full responses, tokens, API keys,
    credentials, customer messages, or provider payloads.
  - If live QA fails, notes identify the next owner area: provider config, model
    quota, RAG health, widget API, prompt boundary, or staging deploy.
- **Validation**:
  - Manual documentation review.

## Sprint 3: Usage Events And Daily Rollups

**Goal**: Add durable tenant-level usage accounting for messages, LLM attempts,
tokens, estimated cost, RAG retrieval, integration events, and relevant error
categories without storing private content.

**Demo/Validation**:

- Tenant usage can be inspected by day.
- Rollups can be regenerated idempotently.
- Usage records never include raw messages, prompts, provider payloads, tokens,
  or credentials.
- Tests prove tenant isolation and rollup idempotency.

### Task 3.1: Add Usage Data Model

- **Location**:
  - `priv/repo/migrations/*_create_usage_events_and_daily_rollups.exs`
  - `lib/chatbot_hub_ve/usage/event.ex`
  - `lib/chatbot_hub_ve/usage/daily_rollup.ex`
  - `lib/chatbot_hub_ve/usage.ex`
  - `test/chatbot_hub_ve/usage_test.exs`
- **Description**: Add append-only usage events and daily rollups with tenant
  ownership and safe dimensions.
- **Dependencies**: Sprint 2 not required for local implementation, but live QA
  metadata decisions should be known.
- **Acceptance Criteria**:
  - Events include `tenant_id`, `event_type`, `source`, `occurred_at`, optional
    references to safe local IDs, counts, token counts, estimated cost micros,
    provider, model, status, error_type, and sanitized metadata.
  - Daily rollups include tenant, date, source/category dimensions, counts,
    tokens, estimated cost, successes, failures, and rate-limit counts.
  - Uniqueness supports idempotent rollup writes.
  - Metadata rejects sensitive keys and excessive payload size.
  - Database constraints enforce tenant ownership where practical.
- **Validation**:
  - `mix ecto.gen.migration create_usage_events_and_daily_rollups`
  - `mix test test/chatbot_hub_ve/usage_test.exs`

### Task 3.2: Emit Usage Events From Existing Boundaries

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/rag/traces.ex`
  - `lib/chatbot_hub_ve/integrations.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
  - `test/chatbot_hub_ve/llm/attempts_test.exs`
  - `test/chatbot_hub_ve/rag/grounding_test.exs`
  - `test/chatbot_hub_ve/integrations_test.exs`
- **Description**: Emit usage events from domain contexts after successful local
  state changes rather than from controllers or LiveViews.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Widget session/message lifecycle emits message usage counts.
  - LLM attempt success/failure emits provider/model/token/cost/error usage.
  - RAG retrieval emits retrieval count, mode, result count, live facts status,
    and embedding status.
  - Integration events emit inbound event count/status categories.
  - Event creation failure does not expose private content and does not cause
    duplicate user-visible side effects.
- **Validation**:
  - Focused context tests listed above.

### Task 3.3: Add Daily Rollup Worker

- **Location**:
  - `lib/chatbot_hub_ve/usage/workers/daily_rollup_worker.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/usage/workers/daily_rollup_worker_test.exs`
- **Description**: Add an Oban worker that aggregates usage events into daily
  tenant rollups.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Worker is tenant/date scoped and idempotent.
  - Worker can run for one tenant/date, all tenants for yesterday, or a bounded
    backfill range.
  - Worker uses the existing `usage` queue.
  - Cron scheduling is explicit and safe for staging.
  - Rollup does not aggregate across tenants.
- **Validation**:
  - `mix test test/chatbot_hub_ve/usage/workers/daily_rollup_worker_test.exs`

### Task 3.4: Add Usage Backfill And Repair Task

- **Location**:
  - `lib/mix/tasks/usage.backfill_rollups.ex`
  - `test/mix/tasks/usage_backfill_rollups_test.exs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add an operator task to regenerate daily rollups from
  existing safe source tables.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Supports dry-run.
  - Supports tenant public ID and date range filters.
  - Prints compact counts only.
  - Does not print raw messages, prompts, responses, provider payloads, tokens,
    or credentials.
- **Validation**:
  - Mix task tests with local data.
  - Manual dry-run in staging.

## Sprint 4: Retention And Pruning

**Goal**: Enforce the default transcript policy and prune operational data in a
controlled, tenant-aware way.

**Demo/Validation**:

- Expired redacted chat messages are pruned or minimized according to policy.
- Stale sessions are expired.
- Oban job pruning remains configured.
- Usage rollups and safe summaries survive message pruning.
- Workers have dry-run or bounded execution paths for staging.

### Task 4.1: Define Retention Policy Configuration

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - `docs/security.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Make retention periods explicit for recent messages,
  sessions, summaries, retrieval traces, LLM attempts, usage events, rollups,
  integration events, and old jobs.
- **Dependencies**: Sprint 3 data model.
- **Acceptance Criteria**:
  - Defaults preserve the existing bounded recent-message policy.
  - Rollups survive longer than event/detail rows.
  - Config is environment-overridable without weakening production by accident.
  - Docs explain what is deleted, minimized, or retained.
- **Validation**:
  - Documentation review against `docs/security.md`.

### Task 4.2: Add Chat Retention Worker

- **Location**:
  - `lib/chatbot_hub_ve/chat/retention.ex`
  - `lib/chatbot_hub_ve/chat/workers/retention_worker.ex`
  - `test/chatbot_hub_ve/chat/retention_test.exs`
  - `test/chatbot_hub_ve/chat/workers/retention_worker_test.exs`
- **Description**: Add tenant-aware pruning/minimization for expired chat
  messages and stale sessions.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Worker only touches rows whose retention boundary has passed.
  - Worker does not delete session summaries required for long-session context.
  - Worker preserves usage rollups and safe attempt metadata.
  - Worker is batch-limited.
  - Tests cover tenant isolation, boundary timestamps, active sessions, expired
    messages, summaries, and idempotent reruns.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/retention_test.exs`
  - `mix test test/chatbot_hub_ve/chat/workers/retention_worker_test.exs`

### Task 4.3: Add Operational Detail Pruning

- **Location**:
  - `lib/chatbot_hub_ve/usage/workers/prune_worker.ex`
  - `lib/chatbot_hub_ve/rag/workers/prune_traces_worker.ex`
  - `lib/chatbot_hub_ve/integrations/workers/prune_events_worker.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/usage/workers/prune_worker_test.exs`
  - `test/chatbot_hub_ve/rag/workers/prune_traces_worker_test.exs`
  - `test/chatbot_hub_ve/integrations/workers/prune_events_worker_test.exs`
- **Description**: Add retention workers for older detailed operational rows
  while keeping daily rollups, summaries, and audit events according to policy.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Detailed usage events can be pruned after rollups exist.
  - Retrieval traces can be pruned or minimized after their retention window.
  - Integration event detail retention is bounded while preserving safe status
    summaries where needed.
  - Audit events are not pruned in this phase unless a separate audit retention
    policy is explicitly approved.
- **Validation**:
  - Focused worker tests listed above.

### Task 4.4: Schedule Retention Jobs Through Oban

- **Location**:
  - `config/config.exs`
  - `docs/deployment/staging-runbook.md`
  - `test/chatbot_hub_ve/oban_config_test.exs`
- **Description**: Add explicit Oban cron scheduling for rollups and retention
  workers.
- **Dependencies**: Tasks 3.3, 4.2, and 4.3.
- **Acceptance Criteria**:
  - Rollups run daily.
  - Retention workers run on conservative schedules.
  - Existing `Oban.Plugins.Pruner` remains configured for job cleanup.
  - Tests or config assertions ensure expected workers are scheduled.
- **Validation**:
  - `mix test test/chatbot_hub_ve/oban_config_test.exs`

## Sprint 5: Security-Safe Telemetry And Sentry

**Goal**: Add operational signals and error reporting without leaking private
content or secrets.

**Demo/Validation**:

- Telemetry includes useful counts and durations for widget API, LLM attempts,
  RAG retrieval, embeddings, Oban workers, and usage rollups.
- Sentry can be enabled in staging with scrubbing before any event is sent.
- Tests prove known sensitive strings are removed or rejected from telemetry and
  Sentry payloads.

### Task 5.1: Define Safe Telemetry Event Contract

- **Location**:
  - `lib/chatbot_hub_ve_web/telemetry.ex`
  - `lib/chatbot_hub_ve/telemetry.ex`
  - `docs/security.md`
  - `test/chatbot_hub_ve/telemetry_test.exs`
- **Description**: Add a small internal telemetry helper and event naming
  convention for safe metadata.
- **Dependencies**: Sprints 1 through 3 can proceed in parallel, but telemetry
  should not block RAG repair.
- **Acceptance Criteria**:
  - Event names cover widget message handling, LLM attempt lifecycle, RAG
    retrieval, embedding generation, usage rollup, and retention pruning.
  - Metadata includes tenant public ID or tenant ID only when safe for the
    target reporter.
  - Metadata rejects or redacts sensitive keys.
  - No raw message text, prompt text, response content, token value, digest,
    provider key, e-commerce credential, or provider payload is emitted.
- **Validation**:
  - `mix test test/chatbot_hub_ve/telemetry_test.exs`

### Task 5.2: Instrument Critical Paths

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/rag/retriever.ex`
  - `lib/chatbot_hub_ve/rag/embeddings.ex`
  - `lib/chatbot_hub_ve/usage/workers/daily_rollup_worker.ex`
  - `lib/chatbot_hub_ve/chat/workers/retention_worker.ex`
  - relevant focused tests
- **Description**: Emit safe telemetry from domain modules and workers.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Critical paths emit start/stop/error or compact status events.
  - Emitted metadata is bounded and sanitized.
  - Tests capture telemetry and assert no sensitive data is present.
- **Validation**:
  - Focused telemetry tests.

### Task 5.3: Configure Sentry With Scrubbing

- **Location**:
  - `lib/chatbot_hub_ve/sentry.ex`
  - `config/config.exs`
  - `config/runtime.exs`
  - `docs/deployment/staging-runbook.md`
  - `test/chatbot_hub_ve/sentry_test.exs`
- **Description**: Configure Sentry for staging/production with
  `before_send`, request body scrubbing, environment name, release metadata, and
  explicit disabled-by-default behavior when `SENTRY_DSN` is absent.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Sentry is disabled when DSN is absent.
  - Sentry environment is `staging` or `production`, not `dev` by accident.
  - Scrubber redacts or drops widget tokens, integration tokens, admin tokens,
    session tokens, provider keys, e-commerce credentials, raw messages, raw
    prompts, provider payloads, authorization headers, cookies, and params
    likely to contain secrets.
  - Tests pass representative sensitive payloads through the scrubber.
- **Validation**:
  - `mix test test/chatbot_hub_ve/sentry_test.exs`

### Task 5.4: Add Log And Error Leakage Regression Checks

- **Location**:
  - `test/support/log_assertions.ex`
  - `test/chatbot_hub_ve_web/plugs/widget_auth_test.exs`
  - `test/chatbot_hub_ve_web/plugs/integration_auth_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router_test.exs`
  - `test/chatbot_hub_ve/ecommerce/credentials_test.exs`
- **Description**: Add reusable tests that assert known secret-like values do
  not appear in logs, errors, telemetry, Sentry events, or rendered admin output.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Tests cover widget token, integration token, OpenRouter key, e-commerce
    credential, raw message, and provider prompt examples.
  - Tests are focused and do not require real external calls.
- **Validation**:
  - Focused security tests.

## Sprint 6: Admin Usage, Health, And Operations Views

**Goal**: Give operators dense, tenant-aware operational visibility without
turning the admin UI into a transcript viewer or secret viewer.

**Demo/Validation**:

- Hub dashboard shows high-level health: usage, LLM attempts, RAG health, Oban
  queue health, retention status, and recent safe errors.
- Tenant activity page shows daily usage and cost estimates.
- RAG page exposes embedding model distribution and failed chunk status.
- Viewer role remains read-only.
- Owner/admin mutation actions are audited.

### Task 6.1: Extend Admin Operations Queries

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Add safe aggregate queries for usage rollups, OpenRouter live
  QA attempt counts, RAG semantic health, retention backlog, and Oban queue
  health.
- **Dependencies**: Sprints 1, 3, and 4.
- **Acceptance Criteria**:
  - All queries are tenant-scoped when called for tenant views.
  - Hub-wide dashboard uses aggregate counts only.
  - Queries never select raw message content, prompt content, provider payloads,
    tokens, or credentials.
  - Query output is small enough for LiveView assigns.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations_test.exs`

### Task 6.2: Add Usage And Health Admin UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/dashboard_live.ex`
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
  - optional `lib/chatbot_hub_ve_web/live/admin/usage_live/index.ex`
  - `lib/chatbot_hub_ve_web/router.ex`
  - `test/chatbot_hub_ve_web/live/admin/dashboard_live_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add dense admin panels for daily usage, cost estimates, live
  LLM QA attempts, retention backlog, RAG health, and recent safe operational
  failures.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - UI follows existing Phoenix LiveView, Tailwind, DaisyUI, and admin component
    conventions.
  - No React, shadcn/ui, Radix, or new frontend runtime is introduced.
  - Panels include loading, empty, degraded, and error states where relevant.
  - Viewer role can read safe summaries but cannot enqueue rollup, pruning, or
    reindex actions.
  - Tables remain compact and readable on mobile admin viewports.
- **Validation**:
  - LiveView tests listed above.
  - Browser smoke after native Mix checks.

### Task 6.3: Add Operator Actions For Rollup And Retention Repair

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
  - optional `lib/chatbot_hub_ve_web/live/admin/usage_live/index.ex`
  - `lib/chatbot_hub_ve_web/admin_audit.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Let owner/admin operators enqueue bounded rollup repair,
  retention dry-run, or tenant-scoped retention jobs from admin screens.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Actions enqueue known Oban workers only.
  - Actions are tenant-scoped.
  - Viewer role is denied.
  - Actions are audited without private content or secrets.
  - Confirmation copy explains impact without exposing implementation details.
- **Validation**:
  - LiveView tests for owner/admin success and viewer denial.

### Task 6.4: Browser QA For Admin Operations UI

- **Location**:
  - `.qa/web/tests/admin-operations.spec.mjs`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add compact browser smoke for admin operations surfaces.
- **Dependencies**: Tasks 6.2 and 6.3.
- **Acceptance Criteria**:
  - Smoke checks dashboard loads.
  - Smoke checks tenant usage/health surface loads.
  - Smoke checks viewer role cannot mutate if test fixture supports it.
  - Smoke output is compact and token-free.
- **Validation**:
  - `cd .qa/web && BASE_URL=http://82.39.186.26:34160 npm test -- --grep "admin operations"`

## Sprint 7: Staging Signoff And Documentation

**Goal**: Make Phase 18 deployable, auditable, and safe to hand off.

**Demo/Validation**:

- Staging semantic RAG gate passes.
- Capped live LLM QA has either passed or is explicitly deferred with a safe
  blocker.
- Usage rollups and retention workers run on staging.
- Sentry is either safely enabled or documented as disabled pending DSN.
- `mix precommit` passes before phase completion.

### Task 7.1: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document the final Phase 18 operational model.
- **Dependencies**: Sprints 1 through 6.
- **Acceptance Criteria**:
  - Architecture doc describes `Usage` context, daily rollups, retention
    workers, and observability boundaries.
  - Security doc describes usage/telemetry/Sentry retention and redaction rules.
  - LLM provider doc describes staging Free-model live QA and attempt caps.
  - Runbook has commands for semantic RAG gate, live LLM smoke, rollup backfill,
    retention dry-run, and Sentry verification.
- **Validation**:
  - Documentation review against `AGENTS.md`.

### Task 7.2: Run Focused And Full Verification

- **Location**:
  - Entire project.
- **Description**: Run narrow tests during implementation and full precommit at
  completion.
- **Dependencies**: Sprints 1 through 6.
- **Acceptance Criteria**:
  - Focused tests pass for RAG, LLM, Usage, retention, telemetry, Sentry, admin,
    and worker changes.
  - `mix precommit` passes.
  - Browser smoke passes for staging widget/admin surfaces when UI changes are
    included.
- **Validation**:
  - `mix test test/chatbot_hub_ve/rag/embeddings/providers/bumblebee_test.exs`
  - `mix test test/chatbot_hub_ve/llm`
  - `mix test test/chatbot_hub_ve/usage_test.exs`
  - `mix test test/chatbot_hub_ve/chat/retention_test.exs`
  - `mix test test/chatbot_hub_ve/telemetry_test.exs`
  - `mix test test/chatbot_hub_ve/sentry_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin`
  - `mix precommit`
  - Compact Playwright smoke for staging widget/admin if browser-facing code
    changed.

### Task 7.3: Record Phase 18 Completion Notes

- **Location**:
  - `docs/archive/phase-18-usage-retention-observability-and-live-llm-readiness-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Record implementation summary, verification, deployment
  notes, live QA result, and remaining Phase 19 inputs before archiving later.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Notes state whether Bumblebee/EXLA semantic embeddings are active in
    staging.
  - Notes state live OpenRouter QA attempt count and safe outcome categories.
  - Notes state rollup and retention schedules.
  - Notes state Sentry enabled/disabled status.
  - Notes identify Phase 19 as tenant niche assistant profiles if still
    desired.
- **Validation**:
  - Final diff review.

## Sprint 8: Deferred Live QA And Worker Hardening

**Goal**: Close the two deferred staging items without expanding Phase 18 into
tenant niche assistant behavior.

**Demo/Validation**:

- Staging can run exactly one operator-approved OpenRouter Free-model smoke
  after the API key and live QA flag are intentionally injected into the
  container.
- A staging tenant can intentionally switch its storefront widget from the fake
  provider to a specific live OpenRouter Free model for client demos and manual
  answer-quality QA.
- Embedding reindex jobs have bounded runtime behavior and do not leave stale
  `executing` rows after a timeout, deploy, or manual inline repair.
- Sentry remains production-only unless a future staging DSN is intentionally
  approved.

### Task 8.1: Wire Staging OpenRouter Live QA Secrets Explicitly

- **Location**:
  - `config/deploy.yml`
  - `config/config.exs`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `.kamal/secrets.staging.example`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add the missing Kamal secret wiring for
  `OPENROUTER_API_KEY`, constrain staging live QA to OpenRouter Free models, and
  add explicit live QA environment controls without making real OpenRouter calls
  part of routine staging smoke.
- **Dependencies**: Phase 18 staging semantic RAG gate remains green.
- **Acceptance Criteria**:
  - `OPENROUTER_API_KEY` is listed under Kamal `env.secret`.
  - `.kamal/secrets.staging.example` documents how to source the key from the
    local deployment shell without committing it.
  - Staging live QA models use `openrouter/free` or model IDs with the
    OpenRouter `:free` variant suffix.
  - Cost metadata and budget policy treat the staging Free-model smoke as a
    request-count-limited QA path, not a paid-model path.
  - `LLM_LIVE_QA_ENABLED` remains disabled by default and is enabled only for
    an intentional smoke deploy or one-off operator run.
  - Verification command prints only `openrouter_api_key_present=true/false`,
    live QA enabled state, and the attempt cap.
  - The key is never printed, rendered, logged, or stored in docs.
- **Validation**:
  - Deploy with the secret wired.
  - Run the safe presence check.
  - Run live smoke only after confirming current OpenRouter Free-model quota.

### Task 8.2: Run One Capped OpenRouter Free-Model Smoke

- **Location**:
  - `lib/chatbot_hub_ve/operations/live_llm_smoke.ex`
  - `docs/deployment/staging-runbook.md`
  - optional safe QA notes in the Phase 18 audit section
- **Description**: Execute one three-attempt maximum smoke through the existing
  chat path using OpenRouter Free models only.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Semantic RAG gate passes immediately before the smoke.
  - The smoke uses only OpenRouter Free model routing configured for staging.
  - The run stops on first auth, quota, timeout, provider, or semantic gate
    failure.
  - Output includes safe attempt IDs, provider, actual model, token counts,
    latency, status, and error type only.
  - No prompts, raw messages, assistant content, provider payloads, tokens, or
    credentials are printed.
  - At least a few OpenRouter daily requests remain available for manual QA.
- **Validation**:
  - Run `ChatbotHubVe.Operations.LiveLlmSmoke.dry_run/2`.
  - Run `ChatbotHubVe.Operations.LiveLlmSmoke.run/2` once when approved.
  - Inspect `LLM.BudgetPolicy.daily_openrouter_attempts/2`.

### Task 8.3: Bound Embedding Worker Runtime And Stale Job Recovery

- **Location**:
  - `lib/chatbot_hub_ve/rag/workers/product_chunk_index_worker.ex`
  - `lib/chatbot_hub_ve/rag/embeddings/providers/bumblebee.ex`
  - `config/config.exs`
  - focused worker tests
  - `docs/deployment/staging-runbook.md`
- **Description**: Add explicit worker-level timeouts or safe cancellation
  guidance so a small number of long-running Bumblebee jobs cannot leave the
  operations dashboard with stale `executing` rows after the chunks are repaired
  another way.
- **Dependencies**: Sprint 1 semantic RAG readiness and Task 8.2 live QA do not
  depend on this unless the queue is actively stuck.
- **Acceptance Criteria**:
  - Product chunk indexing has a bounded runtime per job or a documented Oban
    stale-job recovery flow.
  - Timeout failures are retryable when safe and cancelled when the product is
    no longer relevant.
  - Inline repair or reindex does not require printing raw product content.
  - Admin job summaries distinguish real failures from stale duplicate jobs.
- **Validation**:
  - Focused worker timeout tests.
  - Staging reindex smoke on a small product subset.

### Task 8.4: Add Tenant-Scoped Staging Widget Live LLM Toggle

- **Location**:
  - `priv/repo/migrations/*_add_live_llm_settings_to_widget_settings.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
  - focused widget controller and LiveView tests
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a tenant-scoped widget setting that lets an operator
  choose fake/demo responses or an explicit live OpenRouter model for the
  staging storefront widget. The switch is intended for manual QA and client
  demos after OpenRouter credits are available, while preserving fake/demo as
  the safe default.
- **Dependencies**: Tasks 8.1 and 8.2. Semantic RAG must be green before a
  tenant enables live widget responses.
- **Acceptance Criteria**:
  - Widget settings default to fake/demo LLM mode for every tenant.
  - Admin owner/operator can select `fake` or `live_openrouter` mode per tenant.
  - When live mode is selected, the admin must choose one allowlisted model:
    `openai/gpt-oss-20b:free`, `google/gemma-4-26b-a4b-it:free`, or
    `openai/gpt-oss-120b:free`.
  - The public widget message and stream endpoints read the tenant's widget
    settings server-side and pass OpenRouter `llm_opts` only when live mode is
    enabled.
  - Live widget calls use the same Free-model guardrails as the operator smoke:
    explicit model, zero max price, no provider tools, no reasoning payload,
    tenant daily attempt cap, and OpenRouter capacity limiting.
  - The public widget response does not expose provider API keys, internal
    prompts, provider payloads, raw retrieval traces, or admin-only settings.
  - Admin audit records include mode/model changes but never include secrets or
    raw prompts.
  - If OpenRouter returns auth, quota, timeout, rate-limit, capacity, or provider
    errors, the widget shows the existing safe assistant-unavailable error
    state instead of falling back silently to hallucinated data.
  - Production remains safe by default: live widget mode requires an explicit
    tenant setting and configured server-side OpenRouter key.
- **Validation**:
  - Migration and schema tests for tenant-scoped widget live LLM fields.
  - Context tests for allowed model validation, default fake mode, and tenant
    isolation.
  - Controller tests proving fake mode does not call OpenRouter and live mode
    passes the expected `llm_opts` without exposing secrets.
  - LiveView tests proving only authorized operators can toggle mode/model and
    audit events are written.
  - Staging manual QA:
    - Enable live mode only for `ten_g6PuNsp2Cjaz4cpT`.
    - Select one Free model at a time from weak to strong.
    - Ask one prompt per model through the Spree staging widget.
    - Verify the answer is grounded, helpful, and read-only.
    - Verify `LLM.BudgetPolicy.daily_openrouter_attempts/2` and safe attempt
      metadata after the run.

### Task 8.5: Harden Live Widget Answer Quality And Stream Fallback Audit

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `assets/js/widget_frame.js`
  - focused chat stream, prompt, widget controller, and LLM attempt tests
- **Description**: Tighten the live widget path after manual GPT OSS 20B QA
  showed three Phase 18 readiness gaps: the model returned Markdown that the
  widget correctly displayed as plain escaped text, the degraded-stream state
  used misleading "safe mode" copy while still making a live LLM call, and
  stream fallback could leave the original stream attempt in `started`.
- **Dependencies**: Task 8.4.
- **Acceptance Criteria**:
  - System and RAG prompts require plain text output, no Markdown, no numbered
    bold lists, and no visible citation keys such as `[P1]`.
  - The model is told not to force product recommendations when the retrieved
    catalog does not contain a suitable match.
  - The widget degraded-stream label describes the non-streaming fallback
    honestly and does not imply fake/demo mode or model safety mode.
  - The widget suppresses product cards when the assistant clearly says there is
    no suitable catalog match, avoiding unrelated recommendation cards.
  - If an SSE consumer stops before a terminal `completed` or `failed` event,
    the LLM attempt is marked failed with a sanitized `stream_aborted` error
    instead of remaining stuck in `started`.
  - Assistant content is normalized before storage/rendering to remove common
    Markdown decoration and visible `[P#]` citation keys when weaker models
    ignore the prompt-level formatting instruction.
  - No raw messages, prompts, provider payloads, API keys, widget tokens, or
    credentials are logged or rendered by the new hardening path.
- **Validation**:
  - Focused stream tests cover interrupted stream consumers.
  - Prompt builder tests cover the plain-text response contract.
  - Widget controller tests continue to pass for fake/live and stream endpoints.
  - Static widget JS syntax check passes.

## Testing Strategy

- Use context/unit tests for usage events, rollups, retention policies,
  embedding health summaries, budget caps, telemetry sanitization, and Sentry
  scrubbing.
- Use worker tests for daily rollups, pruning, retention, product chunk
  reindexing, and dry-run behavior.
- Use controller/plug tests only where public widget errors or auth boundaries
  change.
- Use widget controller tests for tenant live/fake LLM mode selection, model
  allowlisting, budget behavior, and safe public error responses.
- Use LiveView tests for admin summary visibility, viewer restrictions, and
  owner/admin enqueue actions.
- Use browser QA only after native Mix checks for admin UI or widget-facing
  changes.
- Never run automated live LLM smoke as part of normal `mix precommit`.
- Never call OpenRouter from tests. Use fake providers, `Bypass`, or stored safe
  metadata fixtures.

## Potential Risks And Gotchas

- **Embedding fallback ambiguity**: If staging silently uses `local:hash-v1`, LLM
  answer QA is not trustworthy. Sprint 1 must gate live LLM QA.
- **Model compatibility**: `sentence-transformers/all-MiniLM-L6-v2` may fail to
  load or return an unexpected shape through Bumblebee. Keep vector dimensions
  stable unless a deliberate migration/reindex plan is created.
- **Resource pressure**: First Bumblebee/EXLA model load can use significant CPU,
  memory, disk, and time on the shared staging VPS.
- **OpenRouter quota**: Free-model requests are scarce and failed requests can
  still consume quota. Smoke must stop on first systemic failure.
- **Provider nondeterminism**: Router-level free-model selection can return
  different models over time. Record actual model IDs in safe attempt metadata.
- **Demo traffic pressure**: Client demos can consume OpenRouter quota quickly
  and Free endpoints can return `429`. Keep tenant-level caps visible before
  enabling live widget mode.
- **Accidental live production behavior**: The widget live LLM toggle must
  default to fake/demo and require explicit tenant configuration plus server-side
  provider credentials.
- **Usage duplication**: Emitting usage from multiple boundaries can double
  count events. Use idempotency keys or clear source ownership.
- **Retention data loss**: Pruning must preserve summaries, rollups, audit
  records, and enough operational metadata for support.
- **Sensitive telemetry**: Telemetry and Sentry must use allowlists or strong
  scrubbing because errors often carry params and headers.
- **Admin UI overload**: Operations views should stay dense and scannable, not a
  transcript explorer or raw log viewer.
- **Phase creep**: Tenant-specific niche assistant profiles are important, but
  they belong in Phase 19 after Phase 18 makes live LLM behavior measurable.

## Open Decisions To Confirm Before Implementation

1. Exact staging live LLM budget cap: keep the default 3 automated attempts and
   5 to 10 reserved manual attempts, or choose a different number.
2. Sentry staging DSN availability: enable Sentry during Phase 18 or prepare the
   scrubbed config path while leaving event sending disabled until credentials
   exist.
3. Semantic embedding acceptance gate: require all active staging chunks to be
   Bumblebee-indexed, or allow a temporary threshold while reindex jobs drain.

## Rollback Plan

- Keep fake/demo LLM as the default fallback for staging widget QA.
- Disable live OpenRouter QA by environment config if provider budget, auth, or
  model availability causes issues.
- Disable or pause new Oban cron entries for rollups/pruning while leaving
  already-written usage tables intact.
- Revert admin UI additions without dropping usage data if a dashboard issue is
  found.
- Keep usage events and rollups append-only during rollback; run a follow-up
  migration only if a schema mistake must be corrected.
- If Bumblebee/EXLA remains unstable, explicitly mark semantic RAG as blocked,
  keep `LocalHash` for deterministic test/local development, and do not spend
  live LLM QA quota until retrieval expectations are reset.
