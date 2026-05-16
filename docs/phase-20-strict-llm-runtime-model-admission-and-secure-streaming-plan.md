# Plan: Phase 20 Strict LLM Runtime, Model Admission, And Secure Streaming

**Generated**: 2026-05-16
**Estimated Complexity**: High
**Status**: In Progress

## Overview

Phase 20 turns the live widget path from “works with selected compatible routes”
into one strict runtime contract shared by staging and production. The phase
owns the remaining reliability work that outgrew Phase 19:

1. A security-safe widget runtime that uses structured JSON answers everywhere,
   keeps shopper-visible streaming public-safe, and may consume provider token
   streams internally only when that improves latency or observability without
   exposing unsafe partial content.
2. A hard model-admission rule: selectable routes must support reasoning,
   function calling/tool use, structured outputs, and `response_format`, and
   must survive a real strict request with `require_parameters: true`.
3. A five-family model set shared conceptually by staging and production:
   `openai/gpt-oss-120b`, `openai/gpt-oss-20b`,
   `google/gemma-4-26b-a4b-it`, one weaker QA family, and one stronger QA
   family. Staging may use `:free` routes only when the exact Free route passes
   the full contract; otherwise staging uses the paid route too.

The goal is not merely to reduce `invalid_response` events. The goal is to make
the allowed runtime smaller, more explicit, easier to audit, and more faithful
between staging and production.

## Implementation Audit - 2026-05-16

- PASS: Added an app-owned strict runtime capability contract covering
  `reasoning`, `tools`, `tool_choice`, `structured_outputs`, and
  `response_format`.
- PASS: Split exact routes into `strict_approved`, `compatibility_only`, and
  `strict_rejected` catalog states instead of assuming every Free family route
  is interchangeable.
- PASS: Added `mix llm.model_audit` so future additions can compare model-level
  and endpoint-level metadata before spending a live probe.
- PASS: Added safe `route_admission_failed` diagnostics for OpenRouter `404`
  responses where no endpoint can satisfy the requested parameter set.
- PASS: Kept `nvidia/nemotron-3-super-120b-a12b:free` as an audit-catalog
  candidate only after its strict probe failed, avoiding a tenant-selector/DB
  constraint mismatch for an unapproved route.
- PASS: Live OpenRouter widget requests now send strict Free-route provider
  policy with `require_parameters: true` and zero-price caps, so incomplete
  routes fail before or during route admission instead of silently falling back
  to looser providers.
- PASS: Added Cerebras as a minimal OpenAI-compatible strict QA provider using
  `cerebras/gpt-oss-120b` as the tenant-visible route id and `gpt-oss-120b` as
  the provider model id, without changing the OpenRouter inference adapter.
- PASS: Cerebras widget requests reuse the same app-level response schema,
  recommendation presentation validation, attempt logging, RAG context, and
  public-safe buffered stream completion path.
- PASS: Direct Cerebras strict smoke passed on 2026-05-16 with
  `gpt-oss-120b`, validating the structured final envelope through the same
  app-side presentation normalizer.
- PASS: Identified and handled one provider-specific schema difference:
  Cerebras rejected `maxItems` in the response schema, so the Cerebras request
  builder removes that provider-unsupported keyword while the app validator
  still enforces card limits after parsing.
- PASS: Identified a second provider-specific Cerebras constraint:
  `tools` and `response_format` are accepted separately but rejected together.
  The Cerebras strict QA route now prioritizes the final structured answer
  envelope and disables tool sending for `live_agentic` Cerebras widget turns.
- PASS: Deployed the hardened Cerebras route to staging on 2026-05-16 after
  the required `kamal app stop -d staging` sequence. `/up` and
  `/widget/v1/embed.js` returned `200`, Chromium widget smoke passed `3/3`,
  and deployed Cerebras widget-settings smoke attempt `133` succeeded with
  `gpt-oss-120b`, `1882` input tokens, `91` output tokens, `390 ms` provider
  latency, `presentation: none`, and `0` product cards.
- FAIL/DEFERRED: A bounded strict live probe for
  `nvidia/nemotron-3-super-120b-a12b:free` returned OpenRouter `404` on
  2026-05-16. Together with the earlier widget-path `404` for
  `nvidia/nemotron-nano-9b-v2:free`, there is currently no verified Free route
  that satisfies the full combined Phase 20 request contract end to end.
- DEFERRED: Full tenant-selector migration to approved paid/staging routes
  remains open because staging currently has no paid OpenRouter credits and no
  exact Free route has passed the complete contract.

## Why This Phase Now

- Phase 19 completed tenant expertise, named runtime profiles, bounded read-only
  tools, durable widget turns, public-safe progress streaming, and the first
  structured-output hardening pass.
- The last staging manual QA exposed the next architectural boundary:
  attempts `122` and `123` failed with `invalid_response` because the final
  answer contract was invalid, attempt `124` succeeded after manual retry, and
  attempt `131` failed before generation because the selected strict Free route
  returned a provider-side `404` for the requested parameter set.
- Exact OpenRouter route metadata is necessary but not sufficient. A route can
  advertise the right individual parameters and still fail the real combined
  request that this app sends.
- Keeping compatibility-only Free routes selectable makes staging less faithful
  to production and preserves the same class of malformed-answer failures the
  stricter contract is meant to remove.

## Research Findings

- OpenRouter structured outputs are requested with
  `response_format.type = "json_schema"` and `strict: true`; OpenRouter also
  documents that structured outputs can be used with `stream: true`.
- OpenRouter routing with `require_parameters: true` filters out providers that
  cannot satisfy the requested parameter set.
- OpenRouter standardizes function calling through the tools interface, so the
  practical admission rule is `tools` plus `tool_choice`, not a separate
  app-specific “function calling” flag.
- Cerebras exposes an OpenAI-compatible Chat Completions API. Its current public
  metadata advertises `gpt-oss-120b` with reasoning, tools, `tool_choice`,
  structured outputs, `response_format`, and streaming support, while
  `llama3.1-8b` lacks reasoning and is therefore not part of the strict
  contract.
- Cerebras accepts strict `response_format` and tools as separate request
  modes, but the API currently rejects the combined shape with
  `"tools" is incompatible with "response_format"`. The widget QA path must
  therefore treat Cerebras as a strict structured-output provider, not as proof
  that the OpenRouter combined tools-plus-schema path will pass.
- The paid routes for `openai/gpt-oss-20b`, `openai/gpt-oss-120b`, and
  `google/gemma-4-26b-a4b-it` currently expose the full hard-parameter set in
  OpenRouter metadata. Their exact Free variants do not currently expose the
  same complete set.
- On 2026-05-16, the OpenRouter model list exposed only two Free routes with
  all required metadata:
  `nvidia/nemotron-nano-9b-v2:free` and
  `nvidia/nemotron-3-super-120b-a12b:free`.
- The latest staging manual QA proved why live probes are still required:
  `nvidia/nemotron-nano-9b-v2:free` failed attempt `131` with a provider-side
  “No endpoints found that can handle the requested parameters” response even
  though its published route metadata advertises the required parameters.

## Clarified Decisions

- Phase 19 is complete; Phase 20 owns the remaining live-widget reliability and
  strict-runtime work.
- Public widget streaming must stay security-first. Internal provider-token
  streaming is allowed only when it preserves final-answer buffering and makes
  the system measurably better.
- Every selectable model/route must satisfy the hard runtime contract:
  reasoning, tools, `tool_choice`, structured outputs, `response_format`, and
  strict OpenRouter routing with `require_parameters: true`.
- The initial three named production families stay:
  `openai/gpt-oss-120b`, `openai/gpt-oss-20b`, and
  `google/gemma-4-26b-a4b-it`.
- Staging should use exact `:free` routes only when those exact routes pass the
  strict contract. Otherwise staging should use the same paid route family used
  in production once credits exist; while staging has no paid credits, paid-route
  verification is deferred rather than simulated with compatibility routes.
- Add one weaker QA family and one stronger QA family, and treat both as valid
  production fallback candidates once verified.
- Prefer a final weaker QA/production-fallback family in the `13B-30B` range.
  While staging has no paid OpenRouter credits, a smaller strict Free route below
  `13B` is acceptable as an **interim zero-credit QA floor** if it passes the
  full hard contract. That interim floor must not be mistaken for the final
  weaker production-fallback family unless it is later approved on its own
  merits.
- Model order is intentionally deferred until the approved five-family set is
  stable.
- Admin model selection remains tenant-level for now; Phase 20 adds stricter
  backend admission, not a new global model-management UI.
- New Free-route verification may spend only `3-6` live LLM attempts total, and
  only on newly proposed Free routes.
- JSON schema should own transport shape. System prompts may keep business
  semantics that schemas cannot express, but redundant prose that re-teaches
  JSON field spelling should be removed when it no longer improves results.

## Prerequisites

- Staging and production OpenRouter credentials remain server-only runtime
  configuration.
- Existing Phase 19 runtime profiles, read-only tool loop, durable turns,
  recommendation-presentation contract, and public-safe progress streaming stay
  in place.
- Current official OpenRouter docs and model/endpoint metadata must be checked
  again immediately before implementation because provider routing is mutable.
- A small live-probe quota must be reserved for newly proposed Free routes only.
- Staging currently has no paid OpenRouter credits, so zero-credit Free-route QA
  is the only live validation path until credits are replenished.

## Target Model Policy

### Hard Route Contract

A route is selectable only when all checks pass:

1. OpenRouter model metadata advertises `reasoning`, `tools`, `tool_choice`,
   `structured_outputs`, and `response_format`.
2. At least one exact routed provider endpoint advertises the same required
   parameters.
3. A real safe probe using the app's actual request shape succeeds with
   `provider.require_parameters = true`.
4. The route returns a final answer that validates against the app-owned JSON
   schema without response-shape retries.

### Intended Five-Family Set

| Role | Production family | Staging route rule |
| --- | --- | --- |
| strong default | `openai/gpt-oss-120b` | use `:free` only if the exact Free route passes the hard contract; otherwise paid |
| weak baseline | `openai/gpt-oss-20b` | same rule |
| alternate weak baseline | `google/gemma-4-26b-a4b-it` | same rule |
| weaker QA comparator | to be selected in Phase 20 | prefer `13B-30B`; while credits are unavailable, a smaller passing Free route may be used as an interim QA floor |
| stronger QA comparator | to be selected in Phase 20 | prefer `>50B`; use Free only if strict probes pass |

### Zero-Credit Staging QA Ladder

Until staging has paid OpenRouter credits:

1. Try to admit one weak or weaker exact Free route first, even if it is below
   `13B`, as long as it passes the complete hard contract end to end.
2. Then try to admit one strong exact Free route, preferably `>50B`, to compare
   the same backend/runtime path under a stronger model.
3. If no weak Free route passes, use the passing strong Free route to verify the
   strict backend contract and explicitly defer faithful weak-vs-strong answer
   comparison until a suitable Free weak route appears or paid staging credits
   are available.
4. Do not reintroduce compatibility-only routes simply to keep a weak model in
   the selector.

## Carried Forward From Phase 19

- Replace compatibility-only Free staging routes with routes that obey the same
  strict runtime contract expected in production.
- Finish the remaining formal live evaluation work only after the route
  admission contract is corrected.
- Re-run manual live widget QA against the final strict runtime, including
  timestamp behavior, public progress states, no-match card suppression, and
  first-card ordering for explicitly recommended products.
- Preserve the safe diagnostics learned in Phase 19 while adding better
  distinction between schema-invalid answers, route-admission failures, and
  provider drift.

## Sprint 1: Formalize The Strict Runtime Contract

**Goal**: Turn the current implicit model assumptions into one explicit,
testable contract used by request building, catalog admission, and QA.

**Demo/Validation**:
- Run focused LLM tests and show that compatibility-only routes are rejected by
  the strict contract.
- Produce a compact capability matrix for the current named model families.

### Task 1.1: Define one app-owned capability contract
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`,
  `test/chatbot_hub_ve/llm/model_catalog_test.exs`,
  `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Represent the required runtime capabilities explicitly,
  including `reasoning`, `tools`, `tool_choice`, `structured_outputs`, and
  `response_format`, and make request construction depend on that single source.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - The hard contract has one canonical definition.
  - Request building cannot silently omit strict capability checks.
  - Existing paid current-model families pass; known incomplete Free routes fail.
- **Validation**:
  - Focused unit tests for catalog capability checks and request builder output.

### Task 1.2: Classify existing routes by strict, paid, and compatibility status
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `lib/chatbot_hub_ve/llm/live_open_router.ex`,
  `docs/llm-provider-evaluation.md`
- **Description**: Replace “Free model” as the primary category with route
  status: strict-approved, strict-pending, or compatibility-only. Remove the
  assumption that every family-level Free variant is acceptable for live widget
  QA.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - The catalog distinguishes family identity from exact route identity.
  - Compatibility-only routes are no longer candidates for final strict QA.
  - Docs explain why paid staging routes may be required.
- **Validation**:
  - Catalog tests plus doc review against official OpenRouter data.

### Task 1.3: Move Phase 19 pending strict-runtime notes into Phase 20
- **Location**:
  `docs/archive/phase-19-tenant-assistant-architecture-and-read-only-tool-orchestration-plan.md`,
  `docs/phase-20-strict-llm-runtime-model-admission-and-secure-streaming-plan.md`,
  `docs/next-integration-roadmap.md`
- **Description**: Close Phase 19 cleanly, keep its historical audit trail, and
  make Phase 20 the only active place for unresolved strict-runtime follow-up.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Phase 19 is archived as complete.
  - The roadmap has exactly one active phase.
  - Remaining work is visible only in Phase 20.
- **Validation**:
  - Documentation diff review.

## Sprint 2: Build Repeatable Model Admission

**Goal**: Make future model additions auditable and reproducible instead of
manual guesswork.

**Demo/Validation**:
- Run one command that checks a candidate model against official metadata and
  emits a compact pass/fail report without exposing secrets or prompts.
- Show that a candidate failing the strict contract is not available for tenant
  selection.

### Task 2.1: Add an OpenRouter model-audit command
- **Location**:
  `lib/mix/tasks/llm.model_audit.ex`,
  `lib/chatbot_hub_ve/operations/model_audit.ex`,
  `test/chatbot_hub_ve/operations/model_audit_test.exs`
- **Description**: Add a command such as
  `mix llm.model_audit --model model/id` that fetches official model and
  endpoint metadata, checks the hard contract, and prints a safe compact report
  for future additions.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Report distinguishes model-level support, endpoint-level support, and
    whether a live probe is still required.
  - Output contains no API keys, raw prompts, or provider payloads.
  - Tests use `Bypass` or provider behaviours rather than live network calls.
- **Validation**:
  - Focused operation/task tests.

### Task 2.2: Add bounded live strict-route probes
- **Location**:
  `lib/chatbot_hub_ve/operations/model_audit.ex`,
  `lib/mix/tasks/llm.model_audit.ex`,
  `docs/deployment/staging-runbook.md`
- **Description**: Extend the audit command with explicit opt-in live probes
  that send the app's real structured request shape with strict routing and
  classify route-admission failures separately from schema-invalid answers.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Live probes are opt-in, capped, and safe by default.
  - The Phase 20 Free-model verification budget is limited to `3-6` total live
    attempts and only newly proposed Free routes.
  - A provider `404` for unsupported parameter combinations is reported as an
    admission failure, not conflated with answer-quality failure.
- **Validation**:
  - Focused tests plus a later staging execution audit.

### Task 2.3: Gate tenant-selectable routes on strict admission
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `lib/chatbot_hub_ve/widget/settings.ex`,
  `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`,
  relevant migrations/tests
- **Description**: Keep the tenant-level selector simple, but expose only
  strict-approved routes for live production-like or agentic use. Keep demo
  behavior available without weakening strict live routes.
- **Dependencies**: Tasks 1.1, 2.1.
- **Acceptance Criteria**:
  - Admins cannot select compatibility-only routes for strict live profiles.
  - Staging and production route variants are explicit and environment-aware.
  - Existing tenant settings migrate safely or fail closed with clear operator
    remediation.
- **Validation**:
  - Widget setting tests, LiveView tests, migration review, and tenant-scoping
    checks.

## Sprint 3: Curate The Five-Family Model Set

**Goal**: Finish the approved model portfolio without pretending that `:free`
and paid variants are equivalent when they are not.

**Demo/Validation**:
- Show the final five-family catalog and exact staging/production routes.
- Show why each route was admitted, deferred, or rejected.

### Task 3.1: Re-verify the initial three model families
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `docs/llm-provider-evaluation.md`,
  model-audit output artifacts if adopted
- **Description**: Recheck `openai/gpt-oss-120b`, `openai/gpt-oss-20b`,
  and `google/gemma-4-26b-a4b-it` against the hard contract. Use paid staging
  routes whenever exact Free variants do not pass.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Each current family has an approved production route.
  - Each staging route is either the exact passing Free variant or the same paid
    route used for production.
  - No route is accepted from family-level marketing text alone.
- **Validation**:
  - Audit command output plus focused catalog tests.

### Task 3.2: Select the weaker QA family
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `docs/llm-provider-evaluation.md`
- **Description**: Evaluate candidate families near the `13B-30B` target and
  select one that passes the hard contract. If no Free route in that range
  passes, choose a paid route rather than a materially smaller surrogate.
- **Dependencies**: Tasks 2.1, 2.2.
- **Acceptance Criteria**:
  - Selection rationale records model size class, exact route, route type, and
    probe result.
  - The chosen model is legitimate for both staging QA and future production
    fallback use.
  - If no suitable Free route exists, the plan records that explicitly instead
    of lowering the bar.
- **Validation**:
  - Metadata audit plus at most the allowed share of the `3-6` Free live probes.

### Task 3.3: Select the stronger QA family
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  `docs/llm-provider-evaluation.md`
- **Description**: Evaluate one `>50B` candidate family and add it only if the
  exact route passes the hard contract and gives meaningful comparison value
  against `openai/gpt-oss-120b`.
- **Dependencies**: Tasks 2.1, 2.2.
- **Acceptance Criteria**:
  - The chosen family has a documented role distinct from the default strong
    model.
  - The route is approved for both staging and future production fallback use.
- **Validation**:
  - Metadata audit plus at most the allowed share of the `3-6` Free live probes.

### Task 3.4: Update environment-specific route policy
- **Location**:
  `config/runtime.exs`,
  `config/deploy.yml`,
  `lib/chatbot_hub_ve/llm/live_open_router.ex`,
  `test/chatbot_hub_ve/llm/providers/open_router/runtime_config_test.exs`
- **Description**: Make exact staging and production route sets explicit so
  staging no longer silently drifts onto unsupported `:free` variants.
- **Dependencies**: Tasks 3.1-3.3.
- **Acceptance Criteria**:
  - Staging and production each expose exactly the approved five routes.
  - Route type (`:free` vs paid) is explicit and justified per environment.
  - Runtime config rejects unapproved routes before provider calls.
- **Validation**:
  - Runtime-config tests and deployment diff review.

## Sprint 4: Harden Structured Answers And Prompt Semantics

**Goal**: Make schema validation the transport authority and keep prompts focused
on business behavior rather than redundant JSON instructions.

**Demo/Validation**:
- Show that schema-invalid outputs are typed precisely and that valid outputs no
longer need prompt prose duplicating JSON field names.
- Run focused invalid-response regression tests.

### Task 4.1: Audit the current answer schema and invalid-response taxonomy
- **Location**:
  `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`,
  `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`,
  `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Separate invalid JSON, missing required fields, blank answer
  text, invalid card keys, and route-admission failures so diagnostics point to
  the actual failing layer.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Safe metadata distinguishes malformed content from provider-route mismatch.
  - Existing attempts like `122`, `123`, and `131` map to different useful
    failure classes.
  - No raw model content is stored.
- **Validation**:
  - Focused tests over each failure class.

### Task 4.2: Remove redundant JSON-shape prompt prose when safe
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  prompt-related tests,
  `docs/llm-provider-evaluation.md`
- **Description**: Keep semantic guidance such as when recommendations should
  be shown, but remove prose that simply restates schema-owned field names or
  syntax if tests and live probes show no regression.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - The schema owns answer shape.
  - Prompt text keeps only business semantics not expressible by JSON Schema.
  - Prompt size does not grow from duplicate instructions.
- **Validation**:
  - Prompt snapshots or assertions plus later live QA comparison.

### Task 4.3: Decide on any bounded non-streaming repair path
- **Location**:
  `lib/chatbot_hub_ve/llm/providers/open_router.ex`,
  `docs/llm-provider-evaluation.md`
- **Description**: Evaluate whether a bounded repair/healing path is still useful
  once strict route admission is in place. Default remains no hidden automatic
  retries unless evidence shows a narrow repair step materially improves valid
  outputs without hiding semantic failures.
- **Dependencies**: Tasks 4.1, 4.2.
- **Acceptance Criteria**:
  - Any repair behavior is explicit, bounded, measured, and documented.
  - If rejected, the docs explain why strict route admission is preferred.
- **Validation**:
  - Design review plus targeted tests if adopted.

## Sprint 5: Add Secure Internal Provider Streaming

**Goal**: Improve the runtime path without leaking partial structured answers or
provider reasoning to shoppers.

**Demo/Validation**:
- Run a live or fixture-backed stream where provider deltas are consumed
  internally, public states remain safe, and the browser receives only the final
  validated answer.

### Task 5.1: Define the internal streaming boundary
- **Location**:
  `lib/chatbot_hub_ve/llm/stream_event.ex`,
  `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`,
  `docs/architecture.md`
- **Description**: Separate provider-internal deltas, tool-call/reasoning items,
  and shopper-public events so the app can gain streaming benefits without
  rendering unsafe partial JSON.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Provider reasoning remains excluded and never public.
  - Partial JSON is never emitted to the widget.
  - Internal stream state can still improve heartbeat, timeout, or latency
    handling.
- **Validation**:
  - Stream parser tests and security review.

### Task 5.2: Keep the public widget stream deterministic and safe
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve_web/controllers/api/v1/widget_controller.ex`,
  widget JS/tests
- **Description**: Preserve public states such as catalog search, thinking, and
  read-only fact lookup while continuing to deliver only one final validated
  answer envelope.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Public event names remain allowlisted and non-sensitive.
  - Final message timestamp is based on finalization, not request start.
  - Duplicate attempts are still shopper-triggered only.
- **Validation**:
  - Controller tests, widget JS tests, browser smoke.

### Task 5.3: Measure whether internal streaming actually helps
- **Location**:
  `lib/chatbot_hub_ve/usage/*`,
  `lib/chatbot_hub_ve/llm/attempt.ex`,
  `docs/llm-provider-evaluation.md`
- **Description**: Add or refine safe timing metrics so the team can compare
  buffered completion vs internal streaming without storing content.
- **Dependencies**: Tasks 5.1, 5.2.
- **Acceptance Criteria**:
  - Operators can compare first-event time, final-answer time, and failure type.
  - No raw deltas, prompts, or reasoning are retained.
- **Validation**:
  - Usage/telemetry tests and safe admin inspection.

## Sprint 6: Verification, Rollout, And Manual QA

**Goal**: Prove the new strict runtime behaves correctly in staging before it is
trusted for production traffic.

**Demo/Validation**:
- Deploy staging.
- Show strict-route admission results, passing smoke tests, and a bounded live
  QA report.

### Task 6.1: Expand the formal evaluation harness for strict-runtime checks
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Carry the Phase 19 evaluation flow forward, but make the new
  strict five-route catalog and contract-failure classes part of the report.
- **Dependencies**: Sprints 2-5.
- **Acceptance Criteria**:
  - Evaluation refuses unapproved routes.
  - Output distinguishes route admission, schema validity, answer quality, and
    shopper-visible UX findings.
- **Validation**:
  - Focused operation tests and dry-run output review.

### Task 6.2: Deploy and run bounded staging verification
- **Location**:
  `docs/deployment/staging-runbook.md`,
  phase audit section in this document
- **Description**: Stop the app first, deploy, migrate if needed, run health and
  browser smoke, then spend only the approved `3-6` live attempts on newly added
  Free routes.
- **Dependencies**: Sprint 6.1.
- **Acceptance Criteria**:
  - Staging exposes only approved exact routes.
  - Any Free route used in staging has a successful strict live probe.
  - No more than the reserved Free-attempt budget is spent.
- **Validation**:
  - `/up`, focused Mix tests, `mix precommit`, compact Chromium widget smoke,
    safe live-probe audit.

### Task 6.3: Run final manual widget QA and close the phase
- **Location**:
  `docs/deployment/staging-runbook.md`,
  `docs/phase-20-strict-llm-runtime-model-admission-and-secure-streaming-plan.md`
- **Description**: Re-run the carried-forward manual QA scenarios against the
  final strict runtime, document pass/fail results, and only then mark Phase 20
  complete.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Manual QA confirms safe public streaming, valid final envelopes, correct
    recommendation-card behavior, and expected tenant expertise behavior.
  - Any remaining issue is either fixed or explicitly moved into a later phase.
- **Validation**:
  - Manual staging checklist plus archived verification notes.

## Sprint 7: Cerebras OpenAI-Compatible Strict QA Provider

**Goal**: Restore real end-to-end staging QA while OpenRouter Free routes do not
currently satisfy the full strict contract.

**Demo/Validation**:
- Select `Cerebras GPT OSS 120B` in the tenant widget settings.
- Run strict widget QA with the same response schema, tenant expertise, RAG, and
  presentation logic used by OpenRouter.

### Task 7.1: Add a minimal Cerebras provider adapter
- **Location**:
  `lib/chatbot_hub_ve/llm/providers/cerebras.ex`,
  `lib/chatbot_hub_ve/llm/providers/cerebras/request_builder.ex`,
  `lib/chatbot_hub_ve/llm/providers/cerebras/runtime_config.ex`,
  `config/runtime.exs`
- **Description**: Add an OpenAI-compatible Cerebras adapter that sends
  `model`, `messages`, strict `response_format`, and hidden low-effort
  reasoning fields without OpenRouter-specific routing parameters. Tools remain
  available only for Cerebras requests that do not also include
  `response_format`, because Cerebras rejects that combined request shape.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - OpenRouter remains the main provider and is not refactored into Cerebras.
  - Cerebras requests do not send OpenRouter-only `models` or `provider`
    routing fields.
  - Provider errors are mapped to typed safe LLM errors.
- **Validation**:
  - `Bypass` provider tests for success, tool calls, errors, and buffered
    stream completion.

### Task 7.2: Add tenant-selectable Cerebras strict QA route
- **Location**:
  `lib/chatbot_hub_ve/llm/live_cerebras.ex`,
  `lib/chatbot_hub_ve/llm/runtime_profile.ex`,
  `lib/chatbot_hub_ve/widget/settings.ex`,
  `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`,
  `priv/repo/migrations/*_add_cerebras_gpt_oss_live_llm_model.exs`
- **Description**: Expose `cerebras/gpt-oss-120b` through the existing tenant
  model selector while sending `gpt-oss-120b` to the Cerebras API.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - No extra admin provider field is required.
  - Existing OpenRouter Free route settings remain valid.
  - The DB check constraint allows the Cerebras QA route.
- **Validation**:
  - Widget settings, runtime profile, router, and controller tests.

### Task 7.3: Run bounded live Cerebras QA
- **Location**:
  phase audit section in this document,
  `docs/deployment/staging-runbook.md`
- **Description**: After deploy and migration, run a small live Cerebras
  smoke first, then expand toward the approved `30-60` attempts only if the
  early attempts reveal actionable failures.
- **Dependencies**: Tasks 7.1, 7.2.
- **Acceptance Criteria**:
  - The first smoke proves strict JSON envelope validity.
  - Manual QA can use the staging widget with `Cerebras GPT OSS 120B`.
  - Any provider-specific structured-output difference is recorded instead of
    treated as automatically equivalent to OpenRouter.
- **Validation**:
  - Direct live smoke, compact browser smoke, and manual widget QA notes.

## Testing Strategy

- Unit tests for model admission, request building, prompt construction,
  structured-answer validation, and stream parsing.
- `Bypass`-backed provider tests for OpenRouter metadata and response variants.
- Focused context tests for tenant-safe widget settings and admin selection.
- Browser smoke for the storefront widget and admin model selector.
- `mix precommit` before rollout.
- Staging live verification only after deterministic tests pass, with a maximum
  of `3-6` real attempts on newly proposed Free routes.

## Potential Risks And Gotchas

- **Metadata drift**: OpenRouter metadata and exact routed-provider behavior can
  change independently. Mitigation: combine metadata audits with opt-in live
  strict probes and keep `require_parameters: true` at request time.
- **No suitable Free weak route**: a Free route in the desired `13B-30B` range
  may not exist while staging has no paid credits. Mitigation: allow a smaller
  strict Free route as an interim zero-credit QA floor if one passes; if none
  passes, use only the passing strong Free route for backend validation and
  defer faithful weak-model comparison rather than weakening the contract.
- **False equivalence between Free and paid variants**: a model family can be
  strong while a specific `:free` route lacks required parameters. Mitigation:
  track exact routes, not only families.
- **Streaming temptation**: provider-token streaming can accidentally leak
  partial JSON or reasoning if public and internal event layers blur.
  Mitigation: keep public events allowlisted and final-answer rendering buffered.
- **Prompt cleanup regression**: removing redundant JSON instructions could
  worsen weaker-model behavior even when schema is strict. Mitigation: compare
  deterministic tests and the bounded live-probe set before keeping removals.
- **Selector migration**: removing compatibility-only routes may leave existing
  tenant settings pointing at routes that are no longer allowed. Mitigation:
  provide explicit migration/fallback behavior and surface it safely to admins.

## Rollback Plan

1. Revert tenant-selectable route changes while preserving stored attempts and
   audit history.
2. Restore the previous exact route allowlist only if emergency compatibility
   behavior is required, keeping `demo` mode available as the safer operational
   fallback.
3. Disable any new internal provider-streaming path behind runtime config if it
   causes regressions, while preserving the public-safe buffered final-answer
   contract.
4. Do not roll back stored safe diagnostics or tenant expertise data unless a
   schema migration specifically requires it.
