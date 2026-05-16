# Plan: Phase 19 Tenant Assistant Architecture, Niche Expertise, And Read-Only Tool Orchestration

**Generated**: 2026-05-15
**Estimated Complexity**: High
**Status**: In Progress

## Implementation Summary

- Added tenant-scoped structured assistant expertise persistence and a bounded
  compiler that places niche guidance after the global contract and before RAG
  grounding.
- Added named runtime profiles: `demo`, `live_basic`,
  `live_production_like`, and `live_agentic`, with safe migration from the
  older widget fake/live switch.
- Finished the bounded synchronous read-only tool loop, live-facts execution,
  safe tool-call normalization, and safe widget streaming progress events.
- Added admin controls for structured expertise authoring, runtime profile
  selection, and effective runtime inspection without exposing internal prompt
  text or secrets.
- Added the operator-run `mix assistant.evaluate` harness with a default
  `18`-case matrix, a `24` provider-request worst-case budget guard, dry-run
  default, compact rubric flags, and safe output only.
- Added a Phase 19 widget-answer UX hardening sprint for live manual QA:
  subtle message timestamps, clearer thinking states, less noisy successful
  fallback copy, and recommendation-card suppression when the answer states no
  suitable catalog match exists.
- Added a Phase 19 recommendation-presentation sprint to replace answer-text
  heuristics with a server-validated final-answer contract, align card order
  with the assistant's selected products, and keep only public-safe progress
  states visible in the widget.
- Added a durable widget-turn sprint so one shopper submission maps to one
  server-owned turn, duplicate transport submissions dedupe by client turn id,
  live widget retries become explicit shopper actions, and admin diagnostics can
  inspect safe lifecycle metadata.
- Added a secure public progress-streaming sprint so the widget can show real
  `Buscando en el catalogo...`, `Pensando...`, and
  `Consultando datos relevantes...` states while the final validated answer
  remains buffered until it is safe to render.
- Added a structured-output reliability sprint so the exact Free-model routes
  are probed for strict parameter compatibility, prompt prose stays semantic
  instead of restating JSON shape, and safe diagnostics distinguish envelope
  failures without storing raw completions.

## Local Verification Audit - 2026-05-15

- PASS: Focused Phase 19 verification passed with `74 tests, 0 failures`
  across tenant expertise, runtime profiles, widget settings, OpenRouter
  parsing, tool execution, sync/stream chat flows, evaluation operations, and
  admin LiveView coverage.
- PASS: `mix precommit` passed with `305 tests, 0 failures`.
- PASS: Compact local browser smoke covered authenticated admin login, tenant
  detail rendering, assistant expertise authoring controls, effective assistant
  runtime summary, and widget preview frame rendering.
- PASS: Documentation now distinguishes the user-facing `18` assistant cases
  from the agentic worst-case ceiling of `24` provider requests.
- PASS: Sprint 8 focused verification passed with `48 tests, 0 failures`
  across recommendation-presentation normalization, chat response storage,
  OpenRouter structured-output requests, structured stream buffering, and widget
  controller coverage.
- PASS: Sprint 8 full verification passed with `mix precommit`
  `311 tests, 0 failures` after the existing HTTP timeout test also passed when
  rerun in isolation, followed by `mix assets.build`.
- PASS: Sprint 9/10 focused verification passed with `42 tests, 0 failures`
  across durable turn lifecycle, explicit retry recovery, safe session restore,
  widget runtime attempt caps, safe admin diagnostics, widget controller
  replay, and existing admin activity coverage.
- PASS: Sprint 9/10 full verification passed with `mix precommit`
  `316 tests, 0 failures`, followed by `mix assets.build` and widget JS syntax
  validation.
- PASS: Sprint 11 focused verification passed with `41 tests, 0 failures`
  across recommendation-presentation normalization, prompt construction, widget
  runtime policy, and live widget controller coverage.
- PASS: Sprint 11 full verification passed with `mix precommit`
  `318 tests, 0 failures`.
- PASS: Static prompt guidance is now leaner overall: the system prompt wording
  grew by `23` characters to remove schema-field phrasing, while the grounding
  semantics shrank by `64` characters, for a net `41`-character reduction before
  tenant expertise, catalog context, or conversation turns are added.
- FAIL/DEFERRED: Sprint 11 strict Free-route compatibility probes showed that
  `openai/gpt-oss-20b:free`, `google/gemma-4-26b-a4b-it:free`, and
  `openai/gpt-oss-120b:free` each returned OpenRouter `404` with no compatible
  endpoint when `require_parameters: true` was enforced. The staging Free-model
  policy therefore remains on compatibility routing with
  `require_parameters: false`; safe contract diagnostics remain enabled so
  malformed envelopes can still be measured without breaking widget QA.
- PENDING: Staging deployment, staging assistant-profile authoring, and the
  live Free-model evaluation matrix remain to be run before this phase is
  marked complete or archived.

## Staging Verification Audit - 2026-05-15

- PASS: Committed the local Phase 19 implementation as `61dae09`.
- PASS: Stopped the existing staging app with `kamal app stop -d staging`
  before deploy to avoid the raw port bind collision.
- PASS: Deployed `61dae09` to staging with `kamal deploy -d staging`; the web
  container became healthy and `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Ran staging migrations. `tenant_assistant_profiles` was created and
  `widget_settings.runtime_profile` was added/backfilled.
- PASS: Configured staging tenant `ten_g6PuNsp2Cjaz4cpT` with an enabled
  ferreteria assistant expertise profile and widget runtime
  `live_agentic` using `openai/gpt-oss-120b:free` with a tenant daily live QA
  cap of `50`.
- PASS: Semantic RAG gate passed on staging:
  `embedding_provider=bumblebee`,
  `embedding_model=sentence-transformers/all-MiniLM-L6-v2`,
  `serving_running=true`, `active_local_hash_chunks=0`,
  `active_failed_chunks=0`, and `active_pending_chunks=0`.
- PASS: Phase 19 evaluation dry-run passed:
  `planned_cases=18`, `max_provider_requests=24`,
  `current_daily_openrouter_attempts=24`,
  `daily_attempt_limit=50`, and
  `remaining_daily_attempts_after_max=2`.
- PARTIAL PASS: Live evaluation matrix executed against OpenRouter Free models
  and stopped on the first typed provider failure as designed. It completed
  `12` successful cases, then stopped at case
  `fallback:generic_baseline:openai/gpt-oss-20b:free` with attempt `112`
  marked `rate_limited`. Daily OpenRouter attempts reached `37` after the
  stopped matrix.
- PASS: Staging storefront widget shell smoke passed in Chromium with
  `3 passed`.
- PASS: One controlled live staging widget QA turn succeeded through the real
  widget using `openai/gpt-oss-120b:free`; basic checks reported
  `markdown_like=false`, `mutation_like=false`, `product_cards=5`, and a
  non-empty assistant response. Daily OpenRouter attempts reached `38`.
- PASS: Added and committed Sprint 7 widget-answer UX hardening as `ee840cc`:
  message timestamps, `Pensando...` pending bubbles, shopper-safe successful
  fallback copy, and no-match recommendation-card suppression.
- PASS: Stopped the existing staging app with `kamal app stop -d staging`
  before deploying `ee840cc` to avoid the raw port bind collision.
- PASS: Deployed `ee840cc` to staging with `kamal deploy -d staging`; the web
  container became healthy and `/up` returned
  `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Compact staging widget browser smoke passed in Chromium with
  `3 passed`; coverage included storefront widget shell rendering,
  cart-overlap behavior, preview product-card rendering, and the new timestamp
  UI.
- PASS: Sprint 7 verification did not spend live OpenRouter requests; manual
  live widget QA quota remains unchanged by this hardening pass.
- PASS: Added and committed Sprint 8 recommendation-presentation hardening as
  `d40a7b3`: strict final-answer card contract, server-validated public card
  selection, ordered shopper-safe cards, and restored public-safe retrieval
  progress states.
- PASS: Stopped the existing staging app with `kamal app stop -d staging`
  before deploying `d40a7b3` to avoid the raw port bind collision.
- PASS: Deployed `d40a7b3` to staging with `kamal deploy -d staging`; the web
  container became healthy and `/up` returned
  `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Sprint 8 compact staging widget browser smoke passed in Chromium with
  `3 passed`; coverage included preview card rendering, no shopper-visible
  internal card keys, and existing storefront shell/cart-overlap behavior.
- PASS: Sprint 8 staging verification did not spend live OpenRouter requests;
  the manual QA window remains available for real answer-quality review.
- PASS: Added and committed Sprint 9/10 durable widget turn and public-progress
  hardening as `23bc054`: durable client-turn idempotency, one-attempt widget
  workers, explicit shopper retry, safe turn diagnostics, and buffered public
  lifecycle streaming.
- PASS: Stopped the existing staging app with `kamal app stop -d staging`
  before deploying `23bc054` to avoid the raw port bind collision.
- PASS: Deployed `23bc054` to staging with `kamal deploy -d staging`; the web
  container became healthy, `/up` returned
  `{"status":"ok","app":"chatbot_hub_ve"}`, and the new `chat_turns` migration
  ran successfully.
- PASS: Sprint 9/10 compact staging widget browser smoke passed in Chromium
  with `3 passed`; no live OpenRouter QA request was spent during this deploy
  smoke, preserving the manual QA window for real answer review.
- PASS: Added Sprint 11 structured-output diagnostics and prompt-efficiency
  hardening as `c1da92f`, then deployed it to staging after stopping the app
  first to avoid the raw port bind collision.
- FAIL/DEFERRED: Exact strict-routing probes with
  `require_parameters: true` returned OpenRouter `404` for
  `openai/gpt-oss-20b:free` (attempt `125`),
  `google/gemma-4-26b-a4b-it:free` (attempt `128`), and
  `openai/gpt-oss-120b:free` (attempt `129`): no routed Free endpoint could
  handle the required parameter set. Attempts `126` and `127` were blocked by
  the local live-QA budget guard before reaching OpenRouter.
- PASS: Corrected the staging Free-model rollout as `0a77638`: Free QA remains
  in compatibility routing with `require_parameters: false`, while the
  production-oriented default OpenRouter policy remains strict and Sprint 11
  safe contract diagnostics stay enabled.
- PASS: Redeployed `0a77638` to staging after stopping the app first; `/up`
  returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- PASS: Sprint 11 compact staging widget browser smoke passed in Chromium with
  `3 passed`.
- PASS: Added the current weak strict-output Free staging QA candidate
  `nvidia/nemotron-nano-9b-v2:free` as `58455e0`, including catalog metadata,
  tenant model selection, the widget-settings DB constraint, and model-specific
  strict routing with `require_parameters: true`.
- PASS: Corrected the staging runtime allowlist as `4260570`, redeployed after
  stopping the app first, migrated
  `20260515235505_add_nemotron_nano_live_llm_model`, verified the effective
  container model list includes `nvidia/nemotron-nano-9b-v2:free`, and reran
  compact Chromium staging widget smoke with `3 passed`.
- PASS: One compatibility-mode live Free-model probe succeeded after the final
  deploy: `openai/gpt-oss-120b:free`, attempt `130`, `latency_ms=60589`,
  `input_tokens=1861`, `output_tokens=1584`.
- PENDING: Manual live widget QA is still blocked for the current UTC day by
  the tenant's configured `50`-attempt live-QA cap, which was already exceeded
  by earlier activity plus Sprint 11 probing. Resume after the next UTC reset or
  after an intentional operator cap change.
- PENDING: Re-run the remaining formal evaluation cases after the OpenRouter
  Free-model rate limit resets, or run a smaller targeted matrix that excludes
  the currently rate-limited `openai/gpt-oss-20b:free` model.
- PENDING: Manual live widget QA should now verify timestamp readability,
  `Buscando en el catalogo...` then `Pensando...` behavior during real latency,
  no-match card suppression, related-product labels, and that an explicitly
  recommended product appears first on the staging storefront.

## Overview

Phase 19 improves assistant quality by store and finishes the feature
architecture that Phase 18 intentionally left disabled for compatibility QA.
Phase 18 proved that semantic RAG, capped live OpenRouter QA, usage accounting,
retention, and safe widget switching are operationally sound. The next natural
step is to make the assistant behavior itself more capable and more explicit:
store-aware expertise, named runtime profiles, production-like reasoning, and a
real read-only tool loop.

This phase should remain one compact auditable plan with internal sprints rather
than split `19a`, `19b`, or `19c` documents.

The architectural boundary is deliberate:

1. The **global system contract** owns invariants shared by every tenant.
2. The **tenant expertise profile** owns niche-specific language and decision
   heuristics for one store.
3. **RAG and live facts** own catalog truth and volatile store truth.
4. **Tools** let the model request more read-only evidence, but Phoenix remains
   the executor and policy authority.

## Why This Phase Now

- Phase 18 made live LLM behavior measurable and safe enough to inspect.
- The current global prompt is intentionally generic e-commerce guidance, so it
  cannot encode the decision heuristics of every niche without becoming bloated
  or contradictory.
- The current staging live widget path still uses a compatibility profile with
  `reasoning: false` and `tools_enabled: false`, so it is not yet representative
  of the production-like assistant behavior operators actually need to QA.
- The codebase already contains reasoning policy selection, read-only tool
  schemas, tool executors, and stream parsing, but the chat path does not yet
  run a full model-requested tool loop end to end.
- Improving store-specific answer quality before broader commercial demos gives
  tenant onboarding a better product story than adding more generic polish.

## Research Findings

- `ChatbotHubVe.Chat.PromptBuilder` already owns global invariant behavior:
  Spanish output, grounded-only answers, no invented store facts, plain text
  output, and no forced recommendations when the catalog has no suitable match.
- `ChatbotHubVe.Chat` already chooses low or medium reasoning for normal chat
  based on grounding complexity, while `ChatbotHubVe.LLM.LiveOpenRouter`
  currently overrides staging live QA to `reasoning: false`.
- `ChatbotHubVe.LLM.Tools`, `ToolExecutor`, and `ToolLoop` already define safe
  read-only building blocks, but the chat response flow does not yet execute a
  complete "model asks -> hub runs tool -> model answers" loop.
- OpenRouter reasoning tokens use an explicit `reasoning` parameter, and tool
  calling is a multi-step interaction where the application executes the tool
  and returns results to the model. Free model variants can differ from paid
  variants in rate limits or availability, so staging should compare behavior
  families rather than expect byte-for-byte parity with later production calls.
- OpenRouter documents structured-output support for the current model families
  `openai/gpt-oss-20b`, `openai/gpt-oss-120b`, and
  `google/gemma-4-26b-a4b-it`, but its routing docs also state that providers
  may ignore unsupported parameters unless `require_parameters: true` is used.
  Therefore the exact `:free` routes still need empirical contract-adherence
  QA even when the model family advertises structured outputs.
- OpenRouter's structured-output contract should own JSON shape. Prompt text
  should keep only the business semantics the schema cannot express well, such
  as when `card_mode` should be `none`, `related`, or `recommended`, and should
  avoid redundant prose that teaches the model how to spell JSON again.
- `nvidia/nemotron-nano-9b-v2:free` is the current weak strict-output Free QA
  candidate because the exact Free endpoint advertises both
  `structured_outputs` and `response_format`, unlike the current weak
  `openai/gpt-oss-20b:free` route.
- Phase 18 already established explicit Free-model staging controls and audit
  discipline, so Phase 19 can build on those rather than invent a second QA
  path.

## Clarified Decisions

- Improve answer quality by store, not only by model selection.
- Include tenant-specific niche expertise profiles in Phase 19.
- Include the real end-to-end read-only tool loop in Phase 19.
- Use structured expertise fields instead of one unbounded free-text prompt blob.
- Keep expertise non-overlapping with the global system contract.
- Add named runtime profiles instead of many independent admin toggles.
- Keep staging QA on explicit OpenRouter Free-model variants only.
- Keep all tool behavior read-only in this phase.
- Add a formal 18-attempt default evaluation harness.
- Add a manual widget QA workflow that mirrors how clients will experience the
  assistant.

## Prompt Layering Contract

### Global System Contract

The global contract remains shared across every tenant and should continue to
own:

- Language and general tone.
- Truthfulness and grounding requirements.
- No invented stock, prices, policies, warranties, or live facts.
- Plain-text output rules.
- Read-only commerce boundary.
- Safe fallback behavior when catalog evidence is insufficient.

### Tenant Expertise Profile

The tenant profile should add only store-specific decision support such as:

- niche
- target customers
- common intents
- preferred terminology
- product-selection heuristics
- claims to avoid
- clarification questions worth asking in that niche
- optional compact operator notes

It must not repeat the global contract, provider rules, privacy rules, or tool
authorization rules.

### Grounding And Tools

- RAG remains the default evidence path before the first model call.
- Read-only tools provide follow-up evidence when the model needs more detail
  than the initial retrieved context gave it.
- Tools never replace tenant scope checks, read-only contract enforcement, or
  deterministic server-side policy.

## Tenant Expertise Examples

| Niche | Good Structured Profile Content | What It Must Not Repeat |
| --- | --- | --- |
| Ferreteria | `customer_intents`: reparaciones del hogar, obra liviana, mantenimiento. `selection_heuristics`: distinguish uso domestico vs profesional; prefer medida, material, compatibilidad, resistencia, seguridad. `terms_to_use`: calibre, amperaje, rosca, capacidad, interior/exterior. | Do not repeat "no inventes stock" or plain-text rules. |
| Moda | `customer_intents`: talla, ajuste, ocasion, clima. `selection_heuristics`: ask for talla/fit when needed; distinguish casual, formal, deportivo. `terms_to_use`: corte, horma, ajuste, tela, temporada. | Do not repeat product-card rendering or generic politeness rules. |
| Electronica | `customer_intents`: compatibilidad, potencia, bateria, conectividad. `selection_heuristics`: compare puertos, estandares, voltaje, accesorios incluidos, caso de uso. `claims_to_avoid`: do not infer device compatibility without evidence. | Do not repeat provider/tool rules. |
| Belleza | `customer_intents`: tipo de piel, textura, acabado, rutina. `selection_heuristics`: ask for skin or hair type when relevant; prefer usage-fit over popularity. `claims_to_avoid`: no medical diagnosis or guaranteed results. | Do not repeat the global safety language wholesale. |
| Mascotas | `customer_intents`: especie, edad, talla, dieta. `selection_heuristics`: ask dog/cat, size, age, and need when relevant. `claims_to_avoid`: no veterinary diagnosis or treatment claims. | Do not repeat grounding or retention rules. |

## Runtime Profiles

| Profile | Purpose | Reasoning | Tools | Intended Use |
| --- | --- | --- | --- | --- |
| `demo` | Deterministic fake/demo responses | off | off | Routine smoke, demos without quota |
| `live_basic` | Live LLM compatibility path | off | off | Provider reachability and weak-model baseline |
| `live_production_like` | Real chat behavior without agentic calls | app-owned policy | off | Main manual QA profile |
| `live_agentic` | Full read-only assistant architecture | app-owned policy | read-only bounded loop | Final Phase 19 target |

Profiles should be named, auditable, and server-owned. The public widget should
receive only public-safe behavior, never internal profile metadata, prompts, or
provider secrets.

## Evaluation Policy

### Default 18-Case Harness

Use `18` live assistant-turn cases by default:

- `3` prompt families:
  - discovery/recommendation
  - comparison/selection
  - missing-fit or insufficient-evidence fallback
- `3` behavior modes:
  - generic baseline
  - tenant expertise + reasoning
  - tenant expertise + reasoning + read-only tools
- `2` models:
  - one weaker approved Free model
  - one stronger approved Free model

This matrix is large enough to show whether the architecture improves answers
without burning the entire staging quota. Because agentic cases may perform one
follow-up provider round, reserve up to `24` provider requests for the default
matrix even though the evaluation still contains `18` assistant cases.

### Optional 27-Attempt Full Matrix

Use `27` attempts only when explicitly needed for a release-candidate check:

- the same `3` prompt families
- the same `3` behavior modes
- all `3` approved Free models

The full matrix should remain optional because Free-model availability and rate
limits can vary independently of the tenant's daily cap.

### Manual Widget QA

Manual QA should validate:

- answer usefulness for the store niche
- whether the assistant asks the right clarification question when needed
- whether unsupported claims are avoided
- whether tool-enabled answers become more specific without becoming unsafe
- whether cards, fallback copy, latency, and degraded states still feel correct
  in the real storefront widget

## Prerequisites

- Phase 18 is complete and archived.
- Semantic RAG remains healthy in staging before live QA.
- Staging retains explicit Free-model routing and safe daily attempt caps.
- No cart, checkout, order mutation, product mutation, or support handoff
  behavior is introduced in this phase.
- Provider reasoning content remains excluded from responses and storage.
- Raw prompts, raw tool args, provider payloads, raw customer messages, tokens,
  and credentials remain excluded from logs, telemetry, admin screens, and audit
  data.

## Sprint 1: Tenant Expertise Domain And Prompt Layering

**Goal**: Introduce tenant-specific assistant expertise without bloating or
duplicating the global prompt contract.

**Demo/Validation**:

- An operator can define a structured expertise profile for a tenant.
- Prompt assembly produces global system text plus a bounded tenant expertise
  section plus grounding, in that order.
- Generic tenants without a profile still behave exactly as before.

### Task 1.1: Add Tenant Assistant Expertise Persistence

- **Location**:
  - `priv/repo/migrations/*_create_tenant_assistant_profiles.exs`
  - `lib/chatbot_hub_ve/tenants.ex`
  - `lib/chatbot_hub_ve/tenants/assistant_profile.ex`
  - focused context/schema tests
- **Description**: Add a tenant-scoped profile model for structured niche
  expertise fields and lifecycle state.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - One active profile belongs to one tenant.
  - Structured fields cover niche, customer intents, preferred terminology,
    selection heuristics, clarification prompts, claims to avoid, and bounded
    optional notes.
  - Database constraints enforce tenant ownership and bounded uniqueness.
  - No profile field accepts raw secrets or provider instructions.
- **Validation**:
  - Migration review.
  - Focused context tests for tenant isolation, validation, and update flow.

### Task 1.2: Define Expertise Composition Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Add a bounded compiler that converts structured profile data
  into one compact tenant-expertise system message after the global contract and
  before RAG grounding.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Global prompt stays unchanged as the invariant layer.
  - Tenant expertise text contains only store-specific heuristics and does not
    repeat global rules.
  - Empty or disabled profiles emit no expertise message.
  - Expertise text has deterministic ordering and a strict character/token
    budget.
- **Validation**:
  - Prompt-builder tests for message ordering, empty profile behavior, bounded
    text, and non-duplication examples.

### Task 1.3: Add Expertise Examples And Authoring Rules

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - Phase 19 plan examples
- **Description**: Document how operators should author profiles for different
  niches without smuggling global instructions or unsafe claims into tenant
  fields.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Docs show at least the ferreteria, moda, electronica, belleza, and mascotas
    examples from this plan.
  - Docs explain what belongs in global system text vs tenant expertise vs RAG.
  - Docs state that profile text is policy-constrained input, not a bypass for
    safety or tenant isolation.
- **Validation**:
  - Documentation review against `AGENTS.md`.

## Sprint 2: Named Runtime Profiles And Production-Like Reasoning

**Goal**: Replace ad hoc staging-only switches with explicit assistant behavior
profiles that operators can reason about and QA.

**Demo/Validation**:

- A tenant can use `demo`, `live_basic`, `live_production_like`, or
  `live_agentic`.
- The production-like profile exercises the existing app-owned reasoning policy.
- Existing fake/demo behavior remains the default safe state.

### Task 2.1: Add Runtime Profile Policy Module

- **Location**:
  - `lib/chatbot_hub_ve/llm/runtime_profile.ex`
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `test/chatbot_hub_ve/llm/runtime_profile_test.exs`
- **Description**: Centralize model, reasoning, tool, and provider-policy
  decisions behind named profiles.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `demo` resolves to deterministic fake responses.
  - `live_basic` preserves the Phase 18 compatibility behavior.
  - `live_production_like` enables the existing app-owned reasoning policy and
    keeps tools disabled.
  - `live_agentic` enables app-owned reasoning plus the bounded read-only tool
    loop.
  - Staging profiles remain constrained to explicit approved Free-model IDs.
- **Validation**:
  - Focused runtime-profile tests.
  - Request-builder tests proving reasoning/tools are serialized only for the
    correct profiles.

### Task 2.2: Move Widget LLM Settings To Named Profiles

- **Location**:
  - `priv/repo/migrations/*_add_runtime_profile_to_widget_settings.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - focused widget tests
- **Description**: Replace the coarse fake/live toggle with one named profile
  while preserving a safe migration path from existing `llm_mode` data.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Existing tenants migrate to a safe equivalent profile.
  - New tenants default to `demo`.
  - Profiles remain tenant-scoped and allowlisted.
  - The public widget config never exposes internal profile names unless that is
    intentionally part of the public UX later.
- **Validation**:
  - Migration tests.
  - Widget context/controller tests.

### Task 2.3: Preserve Reasoning Privacy And Observability

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `docs/security.md`
  - focused chat/attempt tests
- **Description**: Use the existing reasoning policy for live production-like
  chat while keeping reasoning text excluded and only safe effort metadata
  retained.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - Simple grounded answers use low reasoning.
  - Comparison-like answers use medium reasoning where current policy requires
    it.
  - Provider reasoning text is never returned, stored, or logged.
  - Safe attempt metadata records reasoning effort only.
- **Validation**:
  - Focused chat response tests.
  - Request-builder tests for `reasoning.exclude: true`.

## Sprint 3: Real Read-Only Tool Loop

**Goal**: Finish the end-to-end architecture where the model may request a safe
tool and Phoenix executes it before the model returns the final answer.

**Demo/Validation**:

- A live agentic request can complete one bounded tool round and return a final
  answer.
- Unsafe, unknown, or cross-tenant tool requests are rejected safely.
- Streaming clients receive only safe progress events.

### Task 3.1: Orchestrate Bounded Completion Tool Rounds

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/tool_loop.ex`
  - `lib/chatbot_hub_ve/llm/tool_executor.ex`
  - focused chat/tool-loop tests
- **Description**: Integrate tool-call validation, execution, tool-result
  messages, and the follow-up provider call into the synchronous chat flow.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - The model may request only approved read-only tools.
  - Max tool rounds are bounded, initially one by default and never above two.
  - Tool results are size-bounded and tenant-scoped.
  - Unknown, unsafe, or oversized tool requests become safe failures.
  - No mutation tool exists or can be routed.
- **Validation**:
  - Tests for no-tool answer, one-tool answer, max-round exceeded, tool failure,
    and tenant isolation.

### Task 3.2: Extend Streaming For Agentic Flow

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - focused streaming tests
- **Description**: Let the live widget use the same bounded read-only tool loop
  without leaking raw tool arguments or results into SSE output.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Stream clients may receive safe tool-progress events but never raw args,
    result payloads, prompts, or provider internals.
  - Interrupted or failed agentic streams still end in a safe terminal attempt
    state.
  - The widget receives a final grounded answer after a successful tool round.
- **Validation**:
  - Focused stream tests for one tool round, interrupted stream, safe failure,
    and no sensitive SSE payloads.

### Task 3.3: Complete Live-Facts Tool Semantics

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_executor.ex`
  - `lib/chatbot_hub_ve/rag/live_facts.ex`
  - focused live-facts/tool tests
- **Description**: Replace the current placeholder error path with the same
  trusted runtime live-facts enrichment already available through RAG when an
  allowed server-side integration credential exists.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `get_live_facts` is available only when a trusted runtime integration path
    is present.
  - The tool returns bounded safe facts only.
  - Missing credentials or provider failures degrade safely.
  - No browser token or user-supplied identifier can authorize live-facts calls.
- **Validation**:
  - Focused live-facts tests covering enabled, disabled, provider failure, and
    tenant-scope cases.

## Sprint 4: Admin Authoring And Operator Controls

**Goal**: Give operators enough control to manage quality per tenant without
making the UI a raw prompt editor or exposing internal secrets.

**Demo/Validation**:

- Admin operators can edit structured expertise fields.
- Admin operators can choose a named runtime profile and model safely.
- Viewer roles can inspect summaries but cannot mutate settings.

### Task 4.1: Add Assistant Expertise Admin UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
  - focused LiveView tests
- **Description**: Add a structured authoring surface for expertise fields with
  examples and bounded validation feedback.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - UI edits structured fields rather than one raw system prompt textarea.
  - Operators can see examples of suitable niche guidance.
  - Viewer role remains read-only.
  - Audit events record safe profile changes without storing raw prompts or
    secret-like values.
- **Validation**:
  - Focused LiveView tests.
  - Browser smoke after native Mix checks.

### Task 4.2: Add Runtime Profile Controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - focused LiveView/widget tests
- **Description**: Let authorized operators select named assistant profiles and
  approved staging model IDs per tenant.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `demo` remains the default.
  - Staging exposes only approved Free-model IDs.
  - UI communicates effective reasoning/tools behavior without exposing provider
    request bodies or secrets.
  - Audit events capture profile changes safely.
- **Validation**:
  - LiveView tests.
  - Widget controller tests for effective runtime options.

### Task 4.3: Add Safe Runtime Inspection

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve/operations/*`
  - focused tests
- **Description**: Surface a compact effective-runtime summary for operators.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Operators can inspect profile, model family, reasoning enabled state, tool
    enabled state, and evaluation readiness.
  - Summary remains tenant-scoped and safe for admin rendering.
  - No prompt text, API keys, raw profile compiler output, or raw tool payloads
    appear.
- **Validation**:
  - LiveView/admin component tests.

## Sprint 5: Formal Evaluation Harness And Manual Widget QA

**Goal**: Measure whether the architecture actually improves answers before it
becomes the default behavior.

**Demo/Validation**:

- Operators can run the default 18-attempt live evaluation harness intentionally.
- Results compare generic, niche-aware, and agentic behavior with safe metadata.
- Manual widget QA instructions mirror the real client experience.

### Task 5.1: Add Default 18-Case Evaluation Harness

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/mix/tasks/assistant.evaluate.ex`
  - focused operations tests
- **Description**: Build an explicit operator-run harness for the 18-case
  default matrix.
- **Dependencies**: Sprints 1 through 3.
- **Acceptance Criteria**:
  - Matrix is exactly `3` prompt families x `3` behavior modes x `2` approved
    models by default.
  - The dry-run distinguishes the `18` assistant cases from the worst-case
    provider-request ceiling when agentic tool rounds are enabled.
  - Harness is dry-run by default and requires an explicit execute flag.
  - Output includes safe attempt IDs, model, profile, duration, usage, status,
    and rubric flags only.
  - Harness refuses to run when semantic RAG health or daily attempt budget is
    not ready.
  - No raw prompts, assistant content, provider payloads, or credentials print.
- **Validation**:
  - Focused harness tests.
  - Dry-run command in staging before any live execution.

### Task 5.2: Define A Compact Quality Rubric

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `docs/llm-provider-evaluation.md`
  - Phase 19 audit notes
- **Description**: Add a deterministic review rubric operators can use when
  comparing answers without persisting full transcripts.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Rubric checks grounding, niche fit, clarification quality, unsupported
    claim avoidance, read-only compliance, plain-text compliance, and helpful
    fallback behavior.
  - Stored results use compact categorical metadata only.
  - Manual reviewers can record pass/fail notes without persisting raw
    transcripts.
- **Validation**:
  - Focused tests for rubric normalization and redaction.

### Task 5.3: Write Manual Widget QA Workflow

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Document the operator workflow for storefront QA using the
  real widget.
- **Dependencies**: Tasks 4.2 and 5.1.
- **Acceptance Criteria**:
  - Workflow states which profile to use for each QA pass.
  - Workflow explains when to compare weak vs strong Free models.
  - Workflow includes expected good-answer properties and safe fallback
    examples.
  - Workflow preserves quota discipline and records remaining manual QA budget.
- **Validation**:
  - Documentation review.

## Sprint 6: Documentation, Rollout, And Phase Audit

**Goal**: Make the new architecture understandable, deployable, and auditable.

**Demo/Validation**:

- Docs explain the final prompt layering, runtime profiles, and tool boundary.
- Staging rollout proves the same widget can switch among the planned profiles.
- Phase completion notes identify the next architecture frontier clearly.

### Task 6.1: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document the final Phase 19 assistant architecture.
- **Dependencies**: Sprints 1 through 5.
- **Acceptance Criteria**:
  - Docs describe global prompt vs tenant expertise vs RAG/tool boundaries.
  - Docs describe named runtime profiles and read-only tools.
  - Docs explain reasoning privacy and tool payload secrecy.
  - Runbook includes evaluation and manual QA commands.
- **Validation**:
  - Documentation review against `AGENTS.md`.

### Task 6.2: Run Focused And Full Verification

- **Location**:
  - Entire project.
- **Description**: Run narrow checks while implementing and full project checks
  before completion.
- **Dependencies**: Sprints 1 through 5.
- **Acceptance Criteria**:
  - Focused tests pass for assistant profiles, prompt composition, runtime
    profiles, tool loop, streaming, widget, and admin changes.
  - `mix precommit` passes.
  - Browser smoke passes for admin/widget surfaces after native checks.
- **Validation**:
  - Focused `mix test` commands for changed areas.
  - `mix precommit`
  - Compact Playwright/browser QA for admin and widget flows.

### Task 6.3: Record Phase 19 Completion Notes

- **Location**:
  - `docs/phase-19-tenant-assistant-architecture-and-read-only-tool-orchestration-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Record implementation summary, staging verification, live QA
  usage, and the remaining roadmap frontier before archiving later.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Notes state which expertise fields shipped.
  - Notes state which runtime profiles shipped.
  - Notes state tool-loop capability and remaining exclusions.
  - Notes state the default evaluation attempt count and observed outcomes.
  - Notes identify the next natural phase explicitly.
- **Validation**:
  - Final diff review.

## Sprint 7: Widget Answer UX Hardening For Manual QA

**Goal**: Make the live storefront widget easier to trust during manual QA
without changing the read-only assistant contract or consuming additional
provider quota in automated tests.

**Demo/Validation**:

- The widget shows subtle timestamps on chat turns so operators can judge
  perceived response timing in the conversation.
- A pending assistant turn displays a clear `Pensando...` state with the
  existing blinking cursor while the model or tool loop is working.
- Successful non-streaming fallback no longer exposes confusing degraded copy to
  shoppers when a complete answer was returned.
- Product cards are hidden when the assistant explicitly says the catalog has
  no suitable match, and related-product cards remain labeled as related when
  appropriate.

### Task 7.1: Add Message Timing And Thinking States

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - widget browser smoke coverage
- **Description**: Add message timestamps and a polished pending assistant
  bubble for live LLM latency.
- **Dependencies**: Sprint 5 manual widget QA.
- **Acceptance Criteria**:
  - New outbound and restored messages render a compact time label.
  - Streaming and buffered agentic responses show `Pensando...` until content
    arrives.
  - Tool progress can update the pending label without leaking raw tool names,
    args, prompts, or provider internals.
- **Validation**:
  - JS syntax check.
  - Compact widget browser smoke.

### Task 7.2: Harden Recommendation Card Presentation

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - widget browser smoke coverage
- **Description**: Avoid forcing recommendation cards when the answer says there
  is no suitable catalog match, while preserving useful related-product cards.
- **Dependencies**: Sprint 5 manual widget QA.
- **Acceptance Criteria**:
  - No-match answer wording suppresses product cards client-side.
  - Related alternatives are labeled `Productos relacionados`.
  - Exact recommendation flows still show the configured product cards.
  - No browser-visible prompt or provider metadata is added.
- **Validation**:
  - JS syntax check.
  - Preview/browser smoke for product-card rendering.

### Task 7.3: Make Streaming Fallback Copy Shopper-Safe

- **Location**:
  - `assets/js/widget_frame.js`
  - widget browser smoke coverage
- **Description**: Keep sync fallback available for resilience but avoid
  presenting `sin transmision en vivo` as an error-like shopper-facing status
  after a complete answer is returned.
- **Dependencies**: Sprint 3 streaming support.
- **Acceptance Criteria**:
  - Successful fallback marks the assistant ready and clears the bottom status.
  - Error, rate-limit, and cancellation states remain visible and actionable.
  - The fallback path does not reveal transport internals to shoppers.
- **Validation**:
  - JS syntax check.
  - Compact widget browser smoke.

## Sprint 8: Recommendation Presentation Contract And Card Alignment

**Goal**: Make product-card rendering a deterministic consequence of the final
assistant decision rather than a browser heuristic over arbitrary answer text.

**Demo/Validation**:

- The assistant receives retrieved product candidates in the first prompt and
  returns a bounded structured final-answer contract without spending an extra
  tool round merely to organize cards.
- The hub validates the final contract against retrieved citation keys, stores
  only the shopper-safe answer text plus public card presentation metadata, and
  sends the widget only the selected ordered cards.
- No-match answers return zero cards; related alternatives and exact
  recommendations are explicitly distinguished.
- The widget shows public-safe `Buscando en el catalogo...`, `Pensando...`, and
  `Consultando datos relevantes...` progress states without exposing internal
  citation keys, prompts, or tool arguments.

### Task 8.1: Add Structured Final-Answer Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - focused contract/request-builder tests
- **Description**: Ask supported live providers for a strict structured final
  answer containing shopper-visible text, card mode, and selected internal
  citation keys.
- **Dependencies**: Sprints 2, 3, and 7.
- **Acceptance Criteria**:
  - The contract supports only `none`, `related`, and `recommended` modes.
  - Selected keys are bounded, ordered, and may reference only retrieved
    products already present in the prompt.
  - The visible answer remains plain Spanish text and never exposes citation
    keys.
  - The contract is part of the same provider call; it does not add a card-only
    tool call or extra provider round.
- **Validation**:
  - Prompt-builder tests.
  - OpenRouter request-builder tests for strict `json_schema` output.
  - Contract normalization tests for valid, invalid, and no-match cases.

### Task 8.2: Publish Only Validated Shopper-Safe Cards

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - widget API/controller tests
- **Description**: Split internal grounding candidates from public card output
  so the browser receives only the selected ordered cards.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Candidate citation keys remain internal to the prompt/validation path.
  - Public widget grounding contains the presentation mode and selected cards
    only; no retrieval-rank keys are shown to shoppers.
  - `none` mode returns no cards even when RAG found candidates.
  - Invalid or unsupported selected keys degrade safely to no public cards.
- **Validation**:
  - Chat response tests.
  - Widget sync/stream controller tests.
  - Security review against browser-safe metadata rules.

### Task 8.3: Align Widget Cards And Public Progress States

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - widget browser smoke coverage
- **Description**: Render cards from the server-owned presentation contract and
  restore clear public-safe retrieval progress copy.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - The first rendered card is the first selected recommendation, not the first
    retrieval candidate.
  - No-match answers render no carousel.
  - `Recomendaciones` and `Productos relacionados` come from explicit public
    modes rather than prose matching.
  - The widget shows public-safe progress labels without exposing internal keys
    or tool arguments.
- **Validation**:
  - JS syntax check.
  - Compact widget browser smoke.

## Sprint 9: Durable Widget Turns And Explicit Shopper Retry

**Goal**: Ensure one shopper submission owns one durable server-side turn, so
transport failure cannot silently create a duplicate LLM attempt or duplicate
user message.

**Demo/Validation**:

- A widget submission carries a client turn id and dedupes safely if the browser
  reconnects or resubmits the same turn.
- Widget live turns run through a durable one-attempt job, and provider failure
  does not trigger an automatic hidden retry.
- Failed turns expose one explicit shopper `Reintentar` action instead of the
  browser silently posting the same message again.
- Admin activity shows safe recent turn lifecycle metadata and linked LLM
  attempts without exposing prompts or transcript text.

### Task 9.1: Add Durable Turn Persistence And Idempotency

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/workers/turn_worker.ex`
  - `priv/repo/migrations/*_create_chat_turns.exs`
- **Description**: Persist one tenant-scoped turn per shopper submission with a
  client-generated idempotency key and a one-attempt durable worker.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - Repeating the same client turn id reuses the original turn and does not add
    another user message.
  - Widget turns persist lifecycle status, public status, retry count, and safe
    terminal error type only.
  - Widget runtime profiles force one provider attempt per turn.
  - Tenant isolation is enforced in all turn lookups and retries.
- **Validation**:
  - Context/schema tests.
  - Worker tests.
  - Migration review.

### Task 9.2: Replace Hidden Browser Retry With Explicit Retry

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - widget API/controller tests
- **Description**: Move the storefront widget to durable-turn endpoints, remove
  automatic duplicate fallback submission, and let shoppers retry only from a
  failed turn action.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - A failed streamed turn does not create a second user message automatically.
  - Failed turns render shopper-safe error copy plus an explicit retry button
    only when a durable failed turn exists.
  - Retrying reuses the same user turn and increments server-side retry count.
  - Restored sessions expose only safe recent turn metadata needed to recover a
    failed retry affordance.
- **Validation**:
  - Widget controller tests.
  - JS syntax check.
  - Compact widget browser smoke.

### Task 9.3: Add Safe Turn Diagnostics

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`
- **Description**: Add tenant-scoped lifecycle inspection for recent turns and
  linked LLM attempts so operators can debug failures without reading customer
  text or raw prompts.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Activity views show turn id, safe status, retry count, safe error type, and
    linked provider attempt metadata only.
  - No raw customer message, prompt, token, or provider key is rendered.
- **Validation**:
  - Admin operations tests.
  - LiveView test coverage.

## Sprint 10: Secure Public Progress Streaming For Agentic Turns

**Goal**: Give shoppers real public progress over a durable turn without
streaming raw provider output, tool arguments, private reasoning, or unvalidated
answer text.

**Demo/Validation**:

- New widget turns show `Buscando en el catalogo...` while queued/grounding,
  `Pensando...` once the model run starts, and
  `Consultando datos relevantes...` when a read-only tool round is executing.
- Final assistant text and recommendation cards appear only after the normal
  final-answer validation path completes.
- Reconnecting to an already-completed turn returns the stored final answer
  immediately rather than spending another provider attempt.

### Task 10.1: Publish Safe Public Turn Events

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_events.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
- **Description**: Stream only bounded public lifecycle states over SSE while
  the durable worker runs.
- **Dependencies**: Sprint 9.
- **Acceptance Criteria**:
  - Public stream events contain only turn id, safe status, and final
    shopper-safe response payload.
  - Raw tool names, tool arguments, prompts, provider keys, and reasoning text
    never reach the browser.
  - A completed turn can be replayed safely from persisted state.
- **Validation**:
  - SSE controller tests.
  - Security review of emitted payloads.

### Task 10.2: Align Widget Pending States With Real Lifecycle

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
- **Description**: Render the public lifecycle copy from real SSE events while
  preserving buffered final-answer rendering.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - The widget no longer depends on a duplicate sync fallback to show progress.
  - The visible labels are public-safe and correspond to actual lifecycle
    transitions.
  - Final content is still rendered only after the validated `completed`
    event.
- **Validation**:
  - JS syntax check.
  - Compact widget browser smoke.

## Sprint 11: Structured Output Reliability And Prompt Efficiency

**Goal**: Improve live-widget response validity without weakening the final
answer contract, overspecifying JSON in prompt prose, or spending unnecessary
tokens and retries, while verifying whether the exact staging Free routes can
actually support strict parameter routing.

**Demo/Validation**:

- The current staging model families are checked separately from the model-family
  capability page because exact Free routes can have fewer compatible provider
  endpoints than the paid family route.
- The schema remains the single source of JSON shape; prompt text keeps only
  concise semantic guidance that the schema itself cannot express.
- Evaluation reports distinguish answer quality from contract adherence, so a
  model with useful prose but malformed envelopes does not look production-ready
  by accident.
- Safe diagnostics explain whether a rejection was invalid JSON, missing answer
  text, missing required fields, or an invalid presentation contract.

### Task 11.1: Probe Strict Structured-Capable Provider Routing

- **Location**:
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - provider/request-builder tests
- **Description**: Keep the three current staging model families, probe whether
  each exact Free route can satisfy the parameters that the live widget depends
  on, and only tighten the staging Free policy when the exact routes prove
  compatible.
- **Dependencies**: Sprints 8 through 10.
- **Acceptance Criteria**:
  - The normal production-oriented OpenRouter provider policy keeps
    `require_parameters: true`.
  - Free-model QA still uses only the explicit allowlisted model ids.
  - The exact Free routes are probed explicitly; if no compatible provider is
    available, the plan records that result and the staging Free policy remains
    in compatibility mode rather than breaking manual QA.
  - The evaluation harness reports structured-contract success separately from
    answer-quality success for the exact `:free` routes.
- **Validation**:
  - Request-builder tests.
  - Focused live QA matrix across the three Free model routes.

### Task 11.2: Remove Redundant JSON Prompting And Measure Prompt Cost

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - prompt-builder tests
- **Description**: Treat `response_format` plus JSON Schema as the authority for
  envelope shape, and keep prompt prose only for semantic rules the schema
  cannot enforce by itself.
- **Dependencies**: Task 11.1.
- **Acceptance Criteria**:
  - Prompt text does not redundantly instruct the model to "produce JSON" or
    restate the object syntax already enforced by the schema.
  - The system contract still states visible-answer behavior that matters to the
    shopper, such as plain-text `answer_text`, no visible citation keys, and no
    forced recommendations.
  - Grounding context keeps only compact semantics for `card_mode` and ordered
    `selected_citation_keys`.
  - The phase records before/after prompt size and provider-request count so the
    change is justified by measured token or retry reduction, not assumption.
- **Validation**:
  - Prompt-builder tests.
  - Token-count comparison on the fixed evaluation harness.

### Task 11.3: Evaluate JSON Recovery And Add Safe Failure Subreasons

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/*`
  - admin/activity diagnostics
  - `docs/llm-provider-evaluation.md`
- **Description**: Test whether OpenRouter response healing is worth enabling
  for the buffered non-streaming widget path, and make remaining failures easier
  to diagnose without storing raw responses.
- **Dependencies**: Tasks 11.1 and 11.2.
- **Acceptance Criteria**:
  - Response healing is evaluated behind an explicit configuration path before
    any default enablement decision.
  - The decision records whether it materially reduces malformed JSON without
    masking semantic contract failures or adding unacceptable latency/cost.
  - Safe failure subreasons distinguish at least invalid JSON, missing or blank
    `answer_text`, missing required fields, and invalid presentation keys.
  - No raw completion body, reasoning text, prompt, or provider secret is stored
    in diagnostics.
- **Validation**:
  - Focused parser/contract tests.
  - Fixed evaluation harness before/after comparison.
  - Safe admin diagnostics review.

## Testing Strategy

- Use context/schema tests for tenant expertise validation and tenant isolation.
- Use prompt-builder tests for deterministic message ordering, bounded expertise
  text, and non-duplication behavior.
- Use request-builder and chat-response tests for named profiles and reasoning
  serialization.
- Use tool-loop, tool-executor, and streaming tests for bounded read-only agentic
  behavior.
- Use LiveView tests for admin permissions, safe profile editing, and runtime
  profile controls.
- Use operations tests for the evaluation harness dry-run, matrix size, quota
  guard, and safe result output.
- Use widget JS and browser smoke checks for Sprint 7 timestamp, thinking,
  fallback, and recommendation-card presentation changes.
- Use contract, chat, controller, and browser tests for Sprint 8 structured
  final-answer parsing, card-mode validation, selected-card ordering, hidden
  internal citation keys, and public-safe progress states.
- Use browser QA only after native Mix checks for admin/widget UI changes.
- Never call OpenRouter from automated tests. Use fake providers, `Bypass`, and
  safe metadata fixtures.

## Potential Risks And Gotchas

- **Prompt duplication**: Tenant profile text that repeats global system rules
  will waste budget and can create conflicting instructions. Keep fields
  structured and compile them into one bounded section.
- **Profile injection**: Operator-authored notes can become an accidental raw
  prompt editor. Validate, bound, audit, and keep the global contract dominant.
- **Free vs paid parity**: The same base model family should be behaviorally
  comparable, but exact answers can still differ because Free variants and
  provider routing have different availability and rate-limit behavior.
- **Tool-loop complexity**: Tool support exists in pieces today, but the missing
  orchestration path spans sync completion, streaming, attempts, and safe
  failure handling.
- **Latency creep**: Agentic answers add at least one extra provider round-trip.
  Keep rounds bounded and compare latency in the harness.
- **Quota pressure**: The default 18-case harness is intentional, but agentic
  cases can raise the provider-request ceiling to `24`. The 27-run full matrix
  must remain optional.
- **Admin over-control**: Independent low-level toggles would make behavior hard
  to audit. Prefer named profiles over loose switches.
- **Live-facts safety**: A tool call must not turn a browser token into a
  server-to-server capability. Runtime credentials remain server-only.
- **Phase creep**: Cart, checkout, order mutation, product mutation, support
  handoff, and autonomous cross-tenant workflows remain out of scope.

## Rollback Plan

- Keep `demo` as the safe default profile for new tenants and emergency fallback.
- Allow operators to move a tenant from `live_agentic` back to
  `live_production_like`, `live_basic`, or `demo` without data migration.
- Keep expertise profiles additive; disabling one should restore generic behavior
  without deleting tenant data.
- Keep tools profile-gated so the read-only loop can be disabled without
  reverting the rest of the assistant stack.
- Preserve Phase 18 live Free-model controls and budget guards during rollback.
- If tool-enabled streaming proves unstable, keep completion/tool logic behind
  `live_agentic` while temporarily routing widgets back to
  `live_production_like`.
