# Phase 50 Sprint 13 Quality Audit

**Date**: 2026-06-07
**Status**: Complete
**Decision**: GO

## Scope

The audit reviewed the Phase 50 prompt/runtime, AgentMemory, provider-attempt,
evaluation, widget, browser-QA, migration, deployment, and reporting paths.
Three independent reviews covered backend runtime and persistence, widget
security and lifecycle state, and evaluation/deployment truthfulness. The
primary review reproduced findings locally before accepting remediation.

No critical finding was confirmed.

## High Findings

### Provider bodies were retained after redaction

**Impact**: `llm_attempt_io_audits` could retain semantic prompt, assistant,
tool, or provider-error content even after credential and PII redaction. This
violated the Phase 50 body-free audit contract.

**Resolution**:

- Provider request, response, and error JSON now use explicit structural
  projections only.
- Persisted fields retain hashes, original byte counts, model/schema/tool
  controls, role and choice counts, finish reasons, and numeric usage.
- Prompt text, assistant output, tool arguments/results, hidden reasoning, and
  provider error bodies are not persisted.
- The forward migration clears legacy provider JSON bodies while retaining
  dedicated correlation, status, token, cost, hash, and byte-count columns.

### Nested unsafe manifest fields could pass evaluation proof and migration

**Impact**: The evaluation proof checked only shallow aliases, and the Sprint
12 scrub removed only direct unsafe keys. Nested legacy content could remain
while the report claimed hash-only persistence.

**Resolution**:

- Manifest proof recursively checks the complete manifest while preserving the
  structural `layers` and layer `messages` containers.
- Root manifest metadata now uses an explicit allowlist.
- The forward migration recursively removes unsafe aliases and credentials,
  rebuilds layers/messages from explicit structural fields, and preserves
  content hashes rather than content.
- Cross-tenant manifest creation is rejected inside the context.

### Evaluation provider budgets understated the real workflow ceiling

**Impact**: The evaluation planner budgeted two provider requests per turn even
though a bounded planned workflow can use three planner decisions, three native
tool rounds, and one final-answer request. Dry-runs and daily-limit checks could
approve a run whose valid execution exceeded the declared ceiling.

**Resolution**:

- `Chat.Workflow` owns a conservative seven-request per-turn workflow ceiling.
- Evaluation cases and corpora consume that shared ceiling.
- Existing route/retry multipliers still apply after the workflow ceiling.
- Regression tests cover standard, compaction, context, tool, tenant-route,
  corpus, and CLI budget reports.

### Widget state and cross-window initialization races

**Impact**: A delayed session snapshot could overwrite a completed retry,
truncated SSE could look complete, and an unrelated window could attempt to
initialize or rebind the frame. Live failure traces could also retain the
storefront-rendered widget token.

**Resolution**:

- Active sends and retries abort and invalidate stale session refreshes.
- Snapshot application is generation-, session-, and streaming-aware.
- SSE EOF without a terminal `completed` event remains retryable.
- Init and subsequent messages require the actual parent window, matching
  origin, tenant, and immutable widget token.
- Live widget QA disables screenshots, traces, and video.
- Live QA waits through a settled-state interval before declaring the retry CTA
  absent.

## Medium Findings

The following bounded findings were fixed:

- Explicit lower retry caps are now honored by `LLM.AttemptRuntime`; obsolete
  chat-level `max_attempts: 1` overrides were removed so configured route and
  response retries remain available.
- Localized price claims now normalize Spanish and English thousands/decimal
  separators before grounding comparison. The first final staging workflow
  exposed that a localized VES thousands value was being truncated to its
  leading `4 VES`, causing two valid final answers to fail grounding.
  `answer_claims_v2` accepts equivalent localized values without weakening
  exact price validation.
- Attempt inspector association preloads are tenant-scoped.
- Attempt inspector workflow-step metadata uses an explicit operational
  allowlist.
- Runtime atom creation was removed from AgentMemory query planning.
- Provably unreachable Phase 50 and admin helper clauses were removed after
  Dialyzer confirmation.

The following non-blocking items remain:

- Ambiguous provider transport timeouts can still represent a provider-side
  late success before an ordered fallback. Existing generation reconciliation
  corrects accounting when a generation ID is available, but OpenRouter does
  not provide a general request-reservation or cancellation guarantee for the
  pre-response ambiguity. Owner: future provider-runtime reliability phase.
- Evaluation token/cost labels focus on chat workflow requests and do not
  separately attribute every asynchronous AgentMemory population job. Owner:
  future evaluation-accounting refinement.
- `mix quality.agent` still fails the repository-wide Doctor documentation
  coverage threshold. Dependency, Sobelow, Credo, Dialyzer, test, typecheck,
  browser, and xref gates pass; Doctor coverage is not a Phase 50 regression.

## Local Validation

- `mix precommit`: 847 tests, 0 failures.
- `npm --prefix assets run typecheck`: passed.
- `mix xref graph --format stats --label compile-connected`: 0 cycles.
- `mix quality.credo`: passed with no issues.
- `mix dialyzer`: 0 errors.
- `mix quality.security`: passed.
- `mix quality.deps`: no vulnerabilities.
- Local retry-state Playwright: 5 passed.
- Development migration: applied successfully.
- `git diff --check`: passed.

## Staging Closure

The audited application candidate is active on staging:

- Application release:
  `29a4623664042bdd72243f51d98f1a41f1bc4f74`.
- Sprint 12 rollback release:
  `31566e3126a1791852f36216ee6e8e4c51e6e501`.
- The Sprint 13 migration applied successfully during the first Sprint 13
  deployment and remained up for the final candidate.
- Hub `/up` returned healthy and the Rails storefront returned HTTP `200`.
- Responsive storefront QA passed `10` checks with `10` project-specific
  checks intentionally skipped.

The first live run against the initial audited candidate failed safely after
both final-answer attempts were rejected as unsupported `4 VES` price claims.
Safe attempt metadata showed sufficient evidence, successful live facts, and
the same truncated value on both attempts. The localized money parser fix above
was then added, fully revalidated, and deployed.

The final opt-in Rails widget workflow passed in `30.8s`:

- Public session ID: `chat_sess_7BPlhl2KBW5k4yDfmvREIwIb`.
- Widget config responses: HTTP `200`.
- Session creation: HTTP `201`.
- Turn stream: HTTP `200`.
- Retry CTA observed during the cycle: `false`.
- Browser console errors, page errors, and failed widget requests: `0`.
- Screenshots, video, and traces were disabled for the live token-bearing
  storefront frame.

Safe backend correlation showed:

- `1` completed turn with public status `completed`, retry count `0`, and no
  error type.
- `6` provider requests, all succeeded: three planner, two tool orchestrator,
  and one final-answer attempt.
- `15,410` input tokens and `1,942` output tokens.
- `1` recommendation-card response, `0` unsupported product answers, and first
  useful answer on turn `1`.
- Empty attempt and runtime failure summaries.
- Sampled staging logs contained no matched secret, authorization, prompt,
  raw-message, provider-body, exception, or application-error patterns.

No critical finding remains. Confirmed high findings and bounded material
medium findings are fixed. The residual items above are non-blocking and have
explicit future ownership. Phase 50 is approved for closure and archival.
