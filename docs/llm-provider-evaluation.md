# LLM Provider Evaluation

The app should use LangChain through internal `AgenticAssistantPlatformVe.LLM` behaviours. Controllers, jobs, and RAG modules should not call provider SDKs directly.

Phase 6 implemented the internal boundary with a deterministic fake provider. Phase 7 kept that chat-provider boundary unchanged and added product RAG, local embeddings, vector/hybrid retrieval, and safe citations. Phase 8 added OpenRouter as the first real provider while keeping fake as the default for local development and tests. Phase 9 added the first durable redacted summary policy and explicit reasoning policy. Phase 10 moved retrieval to product chunks with local dense embeddings, Postgres full-text search, hybrid scoring, and tenant-safe caching so OpenRouter receives less context. Phase 48 supersedes standalone compaction with the Elixir-native AgentMemory boundary and `ContextAssembler`. Phase 49 centralizes strict structured-output retry/fallback in a shared attempt runtime used by chat phases and AgentMemory specialist calls.

Phase 19 added tenant-aware answer quality architecture on top of that boundary:
structured assistant expertise profiles and a bounded read-only tool loop.
Phase 21 replaces the old blended runtime-profile controls with explicit
workflow contracts and ordered route lists. The intended comparison is now
between direct answers, planned answers, and planned tool answers.
Final chat answers also use a strict structured presentation contract so the
same provider call chooses the shopper-visible answer text, whether cards should
be absent/related/recommended, and the ordered internal citation keys for any
cards the platform may safely expose.

## Initial Provider Strategy

- Prefer cheap, fast external APIs first.
- Keep local inference as an experiment until real traffic proves it is operationally cheaper or required for privacy.
- Route by tenant tier, model quality, retrieval confidence, latency, and cost.
- Store normalized token usage and an attempt-time estimated-cost snapshot for
  every assistant attempt.

## Phase 8 OpenRouter Defaults

- Default fallback order:
  1. `openai/gpt-oss-120b`
  2. `openai/gpt-oss-20b`
  3. `google/gemma-4-26b-a4b-it`
- Optional guarded fallback: `google/gemma-4-31b-it`.
- Target budget: `$50-$100/month` for early traffic assumptions.
- Prompt context policy:
  - target input budget: `5,120` tokens
  - normal cap: `8,192` tokens
  - soft overflow: `10,240` tokens
  - hard cap: `12,288` tokens
  - AgentMemory summary trigger: around `12,000` accumulated redacted recent-message tokens
  - ContextAssembler hard-pressure guard: around `16,000` accumulated redacted recent-message tokens
  - durable summary target: around `2,000` tokens, with a future maximum around `5,000` for unusually complex sessions
- Routing policy:
  - exact model allowlist
  - provider `data_collection: "deny"`
  - provider `require_parameters: true`
  - provider `max_price` guard
  - app-side per-message and per-tenant budget checks

## Phase 48 AgentMemory Context Defaults

- Accepted memory lives in tenant-scoped AgentMemory tables in the app Postgres
  database. Honcho is an architecture reference only, not a runtime dependency.
- Summaries, observations, commitments, conclusions, negative findings,
  contradictions, peer cards, and stale-memory markers are generated from
  redacted recent messages, safe tool outcomes, and public product-card
  metadata only.
- Trigger long-session summarization around `12,000` accumulated redacted
  recent-message tokens.
- Force existing-summary use or deterministic emergency trimming through
  `ContextAssembler` around `16,000` accumulated redacted recent-message tokens.
- Target summaries around `2,000` tokens, with policy room up to `5,000` tokens
  for unusually complex sessions.
- Preserve the latest redacted turns outside summaries and assemble them with
  phase-specific memory layers under the attempt token budget.
- Use narrow fake-provider-backed evals by default. Live provider QA remains
  opt-in and capped.
- LLM-backed derivation, validation, summary, and dream attempts should use the
  lowest reasoning level that satisfies the contract. Use high reasoning only
  for explicit repair or high-risk sessions.
- Never store provider reasoning text, raw prompts, raw provider payloads,
  tokens, credentials, or permanent full transcripts.

## Phase 49 Unified Attempt Runtime

- OpenRouter remains the active production provider path. Honcho remains an
  architecture reference only; the app does not add Honcho, an external memory
  service, or a new provider abstraction.
- `LLM.AttemptPlan` records the safe route/model/execution plan for one
  provider call. `LLM.AttemptRuntime` executes the plan, invokes optional
  caller-owned validators, and returns normalized results. `LLM.AttemptRetryPolicy`
  owns bounded same-route retry and ordered-route fallback decisions.
- Strict planner, final-answer, memory-derivation, and memory-validation calls
  use `response_format`, `structured_outputs`, and post-response contract
  validation. Retryable contract failures such as `invalid_json`,
  `invalid_shape`, and `missing_required_fields` can retry once locally and then
  move to the next ordered route when one is available.
- Tool-call attempts remain a separate mode. They may send provider tools and
  tool choice, but they do not use strict `response_format` validation in the
  same request.
- Assistant evaluation reports include `attempt_runtime_review` and per-case
  `attempt_runtime_diagnostics` with source, workflow phase, attempt type,
  execution mode, route id, retry policy, fallback decision counts, and
  contract-failure labels. Reports must not contain raw prompts, raw messages,
  raw provider bodies, credentials, tokens, or hidden reasoning.

## Phase 50 Prompt Layer And Language Policy

Phase 50 uses Honcho and Hermes-Agent as architecture references only. The app
keeps the Elixir/Phoenix runtime and classifies current prompt inputs so cost,
retry, and manifest decisions can be tested before refactoring prompt wording.

Prompt inputs use three deterministic tiers:

- `stable`: reusable contracts such as planner, tool orchestrator, final answer,
  read-only e-commerce policy, response-format/schema references, and assistant
  voice. These are the future prompt-cache candidates.
- `context`: tenant/session evidence such as tenant expertise, AgentMemory
  summaries, peer cards, conclusions, recall, RAG evidence, live facts, and
  tool evidence.
- `volatile`: current-turn state such as latest message, bounded recent
  transcript, workflow state, planner stage, evidence-review/terminal-decision
  context, retry metadata, and tool-loop summaries.

Model outputs are non-deterministic and are evaluated separately from prompt
inputs. Planner and final-answer outputs should stay strict JSON/schema-bound;
tool-orchestrator outputs should stay in the explicit tool-call execution mode;
all of them must pass app-owned validators before becoming workflow state,
customer-visible answer text, or safe audit metadata.

Language policy:

- Internal contracts may use English for schema/debug precision when it reduces
  ambiguity or token cost.
- Spanish remains the shopper-visible answer language for the current product
  contract.
- Tenant expertise may guide Spanish vocabulary and niche terminology, but it
  must not become an unrestricted prompt editor.
- Future multilingual widget output requires explicit tenant settings,
  evaluation coverage, and a new plan.

Prompt and context manifests should be hash-first. They may record route,
phase, layer IDs, token estimates, input hashes, schema hashes, selected/omitted
reasons, and safe retry labels. They must not contain raw prompts, raw
transcripts, provider payloads, hidden reasoning, credentials, tokens, or raw
tool/e-commerce payloads.

## Evaluation Dimensions

- Median and p95 latency.
- Input/output tokens.
- Estimated cost.
- Tool-call correctness.
- JSON/schema adherence.
- Grounding quality.
- Refusal/fallback behavior.
- Spanish answer quality.
- Product recommendation usefulness.

## Phase 51 Operational Analytics Semantics

The admin analytics read model uses stored runtime evidence, not evaluation
report prose or reconstructed prompts. Its default window is seven UTC days and
all windows are capped at 31 inclusive days.

- First-pass success is a message cohort whose attempt number 1 succeeded.
  Recovered success requires an earlier failed/retrying attempt and a later
  higher-numbered success for the same tenant and user message. These measures
  must not be combined into one generic success rate.
- Terminal failure means the cohort contains a failed/retrying attempt and no
  success inside the selected window.
- Wall latency is the Platform attempt duration. Provider latency is the separately
  stored provider-reported elapsed time. Provider time is partial when absent
  and must never be replaced with wall time.
- Estimated cost is the price snapshot written by the Platform at attempt time.
  Provider actual cost is separately normalized provider usage. Aggregates use
  integer micros and `Decimal`; missing provider cost remains missing coverage.
- Prompt-budget utilization is measured only when a safe context manifest has
  both an input-token estimate and a positive hard cap.
- Memory participation is measured only from explicit safe manifest attribution.
  Historical absence is labeled partial or unavailable.
- Diagnosis dimensions use the same safe failure fields as deterministic admin
  diagnosis. They do not inspect error messages, provider bodies, prompts, or
  customer text.

The earliest reliable dates are May 8, 2026 for attempts, May 15 for turns,
May 18 for prompt budgets, May 24 for provider timing, June 1 for provider
actual cost, and June 3 for memory attribution. Comparisons spanning earlier
dates must display the corresponding coverage limitation.

## Evidence-Based OpenRouter Provider Filters

Do not add static OpenRouter provider `ignore` or `only` filters from a single
bad turn, model-family reputation, or latency alone. The default runtime should
continue to send explicit strict request flags and let OpenRouter choose among
providers that can accept those parameters.

Add an `ignore` rule only after repeated provider-path failures show the same
provider or endpoint failing the same route and workflow phase under the correct
request contract. The evidence should include route id, workflow phase,
requested model, selected OpenRouter provider path, `response_format_sent`,
`structured_output_strict`, `structured_outputs_sent`,
`provider_require_parameters`, Response Healing plugin proof when expected,
finish reason, token counts, wall elapsed time, provider elapsed time, tokens
per second when derivable, and the strict-schema failure class.

Use `only` filters only for short, controlled probes or a documented incident
mitigation where a known-good provider must be isolated. Do not make an `only`
filter the tenant default unless there is a date-stamped reason, rollback path,
and a fresh review showing the narrowed route still meets quality, cost, and
availability needs.

Latency must be interpreted separately from throughput. An 8-second response
with many output tokens may be acceptable model generation time, while
`finish_reason=length`, missing required JSON fields, missing message content,
provider HTTP errors, repeated timeouts, or rejected strict parameters are
provider-conformance or runtime signals. If product policy later decides to
filter by latency, record the product decision separately from schema
conformance evidence.

## Phase 30 And 31 Evaluation Split

The broad quality loop is split so runner construction and model tuning do not
move at the same time:

- Phase 30 owns corpus fixtures, scoring dimensions, failure labels, the
  durable widget-turn runner, safe reports, and triage workflow.
- Phase 31 owns measured tuning of planner/final-answer prompts, context
  budgets, reasoning policy, route order, and default model recommendations.

Provider/runtime and widget/runtime failures must remain separate from answer
quality failures. A provider `429`, timeout, route-admission issue, malformed
provider response, or widget recovery issue is not evidence that prompt wording
or model choice is wrong until the runtime class is excluded from the scoring
denominator.

Evaluation reports should contain safe IDs, aggregate counts, route metadata,
token/cost totals, failure labels, and links to safe prompt manifests or admin
audit surfaces. They must not print full prompts, customer text, assistant text,
provider payloads, widget tokens, integration/admin tokens, provider keys, or
hidden reasoning.

Phase 30 corpus mode is invoked through `mix assistant.evaluate --corpus ...`.
The initial paired corpora are:

- `general_store_baseline_v1`: current general-store staging behavior.
- `hardware_store_niche_probe_v1`: hardware/tool niche behavior against the same
  active staging tenant, catalog, widget path, workflow contract, route order,
  and provider budget rules.
- `general_store_long_chat_service_v1`: human-realistic long ecommerce service
  conversation used to evaluate compact context, continuity, and price intent
  after memory pressure.

The evaluator classifies catalog fit before judging niche quality. If the active
general-store catalog has no suitable hardware evidence, an honest no-match is a
pass for truthfulness; an invented recommendation is a failure. Explicit quality
labels include `invented_product`, `identifier_leakage`,
`price_comparison_missing`, `price_comparison_wrong_order`,
`catalog_fit_absent`, and `card_text_mismatch`.

Price comparison is a measured dimension, not the whole quality goal. The model
should compare prices using the available catalog currency or reference price,
but Phase 30 records whether the answer had sufficient price evidence and leaves
broad ranking/prompt tuning to Phase 31.

Reports also include prompt-context review flags for planner versus final-answer
cost. A planned workflow can legitimately spend one planner request and one
final-answer request for one shopper-visible turn, but Phase 30 should surface
when the planner appears to add redundant context or cost so Phase 31 can compare
it with an effective direct-answer or medium-effort answer.

## Workflow-Version Eval Gate Boundary

Phase 66 workflow eval gates reuse the safe report discipline from this
assistant evaluation subsystem, such as aggregate counts, failure labels,
attempt/runtime summaries, token and budget summaries, and safe per-case
metadata. They are a separate activation-evidence boundary for immutable
workflow versions.

The required Phase 66 gate uses app-managed deterministic golden tasks through
the shadow workflow runtime. It does not require the live widget-turn runner,
live providers, raw customer transcripts, raw prompt bodies, or arbitrary
operator-authored eval messages. Live provider evaluation remains useful for
staging quality and route review, but it is not the required Phase 66 activation
gate.

Phase 30 completion baseline, captured from staging on 2026-05-21:

- Tenant/profile: active staging tenant with `Ferreteria y herramientas`.
- Workflow and route: `planned_tool_answer` through `cerebras/gpt-oss-120b`.
- Report path in staging:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T022034Z-ten_g6PuNsp2Cjaz4cpT.json`
- Result: 6 completed cases, 0 runtime failed cases.
- Remaining answer-quality failure labels:
  `price_comparison_missing` in 2 cases.
- `identifier_leakage` and `product_existence_accuracy` passed in all measured
  cases.
- No prompt-context review flags were emitted.

Phase 31 should evaluate long-chat behavior with realistic e-commerce service
dialogue instead of repetitive synthetic filler. The important AgentMemory
checks are product continuity, summary accuracy, stale-memory handling,
negative-finding retention, and whether ContextAssembler still provides the
shopper's current price/ranking criterion under token-budget pressure.

The active staging Spree storefront is a general store, so Phase 31 should run
both a real general-store baseline and a temporary hardware/tools niche-stress
pass against the same tenant, origin, catalog, widget path, workflow contract,
route, and provider budget. The niche-stress pass intentionally checks whether
`Ferreteria y herramientas` expertise causes hallucinated or overconfident
recommendations when the general catalog has weak, unrelated, or no matching
hardware evidence. Staging should be restored to the general-store tenant
profile after the run.

`planned_tool_answer` remains the production-like baseline, but Phase 31 may compare
it with `direct_answer` on the same price-comparison and long-chat cases. The
comparison should decide per failure class whether planning adds useful tool,
retrieval, or context value, or whether a direct answer is equally good with
lower cost and latency.

The evaluator supports this comparison with
`--workflow-contracts direct_answer,planned_tool_answer`. This expands each selected
corpus case across both workflows and prints the per-case provider-request
ceiling before any live provider call is spent.

Price-comparison scoring must follow the customer's wording. Cases should tag
whether the shopper asked for cheapest, premium/expensive, best value, or a
neutral comparison. Internal identifiers should stay out of customer-visible
answers unless they are explicitly customer-facing store identifiers.
The presentation layer removes obvious internal identifier fragments from model
answer text before customer display and records the cleanup as a presentation
issue for audit.

Phase 31 completion on 2026-05-21 added local fallback for invalid required LLM
summary output. That report predates Phase 48 and is historical context for the
new AgentMemory summary and context-assembly quality gate. Failed provider
summary attempts remain auditable, but the customer turn can continue with a
deterministic redacted summary when the current contract allows it. The latest
Phase 31 staging long-chat report is
`/tmp/assistant_evaluation/assistant-evaluation-20260521T124525Z-ten_g6PuNsp2Cjaz4cpT.json`:
direct workflow completed with summary continuity and no identifier leakage,
while planned workflow hit provider runtime/rate-limit failure during repeated
Cerebras QA. Treat planned route reliability as route-selection input, not as an
answer-quality failure.

Phase 48 Sprint 13 staging completion baseline, captured on 2026-06-04:

- Deployed staging commit:
  `ccf7153551b67b931bea6350635e6d8eab1d4197`.
- Tenant/origin: `ten_g6PuNsp2Cjaz4cpT`,
  `http://82.39.186.26:34159`.
- Runtime path: widget-authenticated `planned_tool_answer` with AgentMemory
  context assembly and tenant OpenRouter routes.
- Dry-run cap: top 4 tenant OpenRouter routes, `8k` prompt budget,
  `daily_attempt_limit=220`, `rpm_limit=30`, `token_budget=420000`,
  `max_provider_requests=136`, `current_daily_openrouter_attempts=20`, and
  `remaining_daily_attempts_after_max=64`.
- Route order under test:
  `openrouter/deepseek/deepseek-v4-flash`,
  `openrouter/minimax/minimax-m2.7`,
  `openrouter/openai/gpt-5.4-nano`,
  `openrouter/google/gemini-3.1-flash-lite`.
- Live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260604T192919Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Result: 5 completed cases, 0 runtime failed cases. The long-chat AgentMemory
  case completed through session `chat_sess_iZKl_qj3ClZFAV9lRsmmyOIA`.
- Runtime fix validated: phase-level OpenRouter structured-output validation now
  falls through to the next ordered tenant route after the primary route retry
  fails. The pre-fix staging failure was captured in
  `/tmp/assistant_evaluation/assistant-evaluation-20260604T190750Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Remaining answer-quality labels: `price_comparison_missing` in 3 cases.
  Identifier leakage passed in all measured cases.
- Public widget HTTP smoke passed through session
  `chat_sess_Jc8T17bJ7quR_CoYyT9JILu2`: 3 message posts returned `201`, the
  follow-up stayed in the plumbing context, and the read-only contract check
  passed. The smoke did not print the widget token or raw messages.

## Phase 22 Workflow Contracts

| Workflow | Planner | Final reasoning | Tools | Primary use |
| --- | --- | --- | --- | --- |
| `direct_answer` | off | app-owned policy | off | one-step baseline and cheap compatibility checks |
| `planned_tool_answer` | tenant-configured structured planner with bounded workflow state | planner/runtime recommendation clamped by tenant bounds | native OpenRouter tool orchestration when supported; planner-to-final fallback for demo, free, or non-native routes | normal production-like widget path |

`planned_tool_answer` is the canonical planned workflow contract. Legacy
`planned_answer` input should be normalized to `planned_tool_answer` instead of
preserving a separate runtime branch.

Phase 47 fixes the planned runtime budget server-side. Tenant settings must not
control native tool round counts. The bounded planner stages are
`initial_plan`, optional `evidence_review`, and optional `terminal_decision`.
After server evidence, `evidence_review` may request one materially different
tool attempt; otherwise the workflow must move to a final answer or the minimum
useful clarification. Hitting `terminal_decision` or the cap is expected bounded
behavior, not a timeout, unless provider/backend timing metadata separately
shows a failed or expired request.

Tenant expertise belongs between the global system contract and grounding. Good
profiles describe store domain, customer segments, jobs to be done, customer
language, selection dimensions, disambiguation policy, and niche boundaries.
They should not repeat global truthfulness, privacy, provider, formatting, or
read-only rules, and they should not list exact product facts that belong in
catalog/RAG/live facts.

The benchmark task supports dry-run cost estimates without a key and real OpenRouter calls only when `OPENROUTER_API_KEY` is present. Runtime cost estimates resolve from the active configured `provider + model` pricing scenario when one exists, then fall back to the model catalog:

```bash
mix openrouter.benchmark --dry-run --limit 1
mix openrouter.benchmark --limit 5
```

## Phase 8 Candidate: OpenRouter

OpenRouter is the first real chat-provider because it gives one OpenAI-style API surface for multiple models. The adapter lives behind `AgenticAssistantPlatformVe.LLM` and uses `Req`, runtime server-only keys, safe typed errors, normalized usage, SSE stream parsing, and `Bypass` tests.

OpenRouter should not be used as the catalog search engine. Retrieval stays local through PostgreSQL full-text search, `pgvector`, chunk embeddings, and the `RAG` boundary so the app spends LLM tokens only on compact grounded answers, not on scanning catalogs.

## Staging Live QA

Staging uses fake/demo responses for routine widget smoke. Real OpenRouter QA is
explicit and capped through the live QA budget guard. The default automated cap
is 3 OpenRouter attempts per tenant/day, and live smoke uses the existing
`Chat` and `LLM` boundaries instead of calling provider modules directly.

Before a live smoke, run the semantic RAG gate. If Bumblebee/Nx/EXLA is expected
but active chunks remain on `local:hash-v1`, pending, or failed, fix/reindex RAG
before spending OpenRouter Free-model request quota.

Useful operator commands:

```bash
mix rag.semantic_gate --tenant-public-id ten_...
mix llm.staging_smoke --tenant-public-id ten_... --origin http://82.39.186.26:34159
mix llm.staging_smoke --tenant-public-id ten_... --origin http://82.39.186.26:34159 --execute
```

The smoke output prints safe attempt IDs, provider/model, token counts, latency,
and error type only. It does not print prompts, assistant content, provider
payloads, API keys, widget tokens, or credentials.

### Structured Widget Answers

Live widget requests use a strict JSON Schema response format for the final
answer envelope. The schema owns the transport shape; prompt prose should keep
only shopper-facing and business semantics that the schema cannot express well,
such as when cards should be omitted or which selected products should appear
first.

The normal OpenRouter provider policy uses `require_parameters: true` when the
route must guarantee support for reasoning, tools, or structured-output
parameters. Phase 36 removes the temporary paid GPT-OSS planner-low route
override: planner effort is tenant-configurable and defaults to `medium`, while
final-answer effort is the planner/runtime recommendation clamped by tenant
minimum/maximum bounds. Paid OpenRouter production routing sends an ordered
`models` fallback list in one OpenRouter request and uses
`provider.require_parameters=true`, `allow_fallbacks=true`, default
`data_collection="deny"`, preferred p90 throughput of 50 tokens/second, and
price sorting among preferred candidates. Direct Cerebras remains a parity QA
route, not the default production fallback.

Free staging models are tracked per exact route instead of treated as one
interchangeable class. On 2026-05-15, exact live probes for
`openai/gpt-oss-20b:free`, `google/gemma-4-26b-a4b-it:free`, and
`openai/gpt-oss-120b:free` each returned OpenRouter `404` because no routed Free
endpoint could satisfy the required parameter set. On 2026-05-16,
`nvidia/nemotron-nano-9b-v2:free` and
`nvidia/nemotron-3-super-120b-a12b:free` both advertised the full required
metadata set, but each failed a real strict combined request with provider-side
`404` route-admission errors. No exact Free route is therefore currently
approved for the full Phase 20 runtime contract. Failed candidates can remain
in the model audit catalog for future rechecks, but they should not be promoted
into tenant-visible selectors until a strict live probe succeeds.

Because OpenRouter Free routes are not currently enough for strict staging QA,
Phase 20 also uses Cerebras as a minimal OpenAI-compatible QA provider. The
tenant selector stores the explicit route id `cerebras/gpt-oss-120b`, while the
provider request sends `model: "gpt-oss-120b"`. This keeps the app-level
contract shared with OpenRouter: same prompt assembly, same RAG and tenant
expertise, same strict response schema, same read-only tool envelope, same
presentation validator, and same widget rendering path. Cerebras is not treated
as proof that OpenRouter will behave identically; each provider must pass the
same app-side validation. `llama3.1-8b` is intentionally excluded from this
strict path because Cerebras metadata does not advertise reasoning for it.
Cerebras currently rejects `maxItems` in the JSON Schema response format, so the
Cerebras adapter removes that provider-unsupported schema keyword before sending
the request. The app still validates selected-card limits after parsing, so this
does not loosen the local presentation contract. Cerebras also rejects requests
that combine `tools` with `response_format`. Phase 22 avoids that conflict by
removing provider tool calls from the normal widget workflow: the planner emits
a structured discovery plan, the platform runs `search_products` when needed,
deterministically enriches merged candidates with available live facts
server-side, and the final answer phase sends the strict schema with provider
tools disabled. The same logical workflow is used for OpenRouter and Cerebras.

### Phase 45 Strict Schema Audit Baseline

Phase 45 starts from the staging finding that the app is already sending the
important strict OpenRouter request flags for required schema phases:
`response_format.type=json_schema`, `json_schema.strict=true`,
`structured_outputs=true`, `provider.require_parameters=true`, and no tools on
strict planner/final-answer schema calls. The main observed failures are model
or provider conformance, missing message content, truncation, timeout, and the
older hidden OpenRouter model-fallback candidate.

Operators can generate a safe per-session report with:

```bash
mix llm.strict_schema_report --chat-session-public-id chat_sess_...
mix llm.strict_schema_report --chat-session-public-id chat_sess_... --format json
```

The report resolves tenant scope from the session, includes only operational
metadata, and omits raw prompts, raw customer text, raw provider payloads,
credentials, widget tokens, and hidden reasoning. It summarizes attempt ids,
workflow phase, ordered route metadata, selected OpenRouter provider path,
strict request flags, plugin flags, finish reason, token counts, latency, broad
`failure_category`, and the Phase 45 strict-schema-specific label.

Strict-schema-specific labels are intentionally separate from historical
`failure_category` values so existing dashboards stay stable. The route-decision
labels are:

- `invalid_json`
- `invalid_shape`
- `missing_message_content`
- `structured_output_truncated`
- `timeout`
- `route_admission_failed`
- `provider_http_error`

Phase 45 Sprint 2 removed hidden OpenRouter model fallback candidates from the
ordered-route path. Ordered routes are now the runtime fallback system: each
route emits one primary candidate, each OpenRouter ordered-route request sends
one model, and retryable strict schema failures use route-local retry budget
before moving to the next ordered route.

Phase 45 Sprint 9 removes the legacy OpenRouter fallback-model settings from
the active Widget schema, changesets, runtime attrs, route candidate generation,
and new admin audit events. The database cleanup drops the obsolete fallback
columns after ordered routes have become the only runtime fallback mechanism.
Rollback recreates the columns with safe historical defaults, but historical
per-tenant fallback values are intentionally not restored because they no longer
affect runtime behavior.

Malformed final envelopes remain provider-response failures even when the prose
inside them looks useful to a human reviewer. Store only safe diagnostics such
as `invalid_json`, `missing_required_fields`, `blank_answer_text`,
`invalid_presentation_keys`, and `route_admission_failed`; do not persist raw
completions, reasoning text, or prompts to debug these cases. Phase 45 Sprint 3
now requests OpenRouter Response Healing by default for strict non-streaming
schema calls and audits `plugins_sent`, `plugin_ids`, and
`response_healing_requested` so live comparisons can measure whether malformed
envelopes drop without hiding semantic failures or adding unacceptable latency.

### Phase 51 Deterministic Operator Diagnosis

Phase 51 derives `failure_diagnosis_v1` at read time instead of persisting a
second failure label. The ordered rules consume only allowlisted operational
evidence: attempt status and error type, broad failure and contract categories,
strict-schema category, workflow phase, retry/fallback decision, route
exhaustion, safe provider HTTP status, and whether a later sibling attempt
succeeded.

The canonical operator categories are:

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

Rule precedence is versioned in
`AgenticAssistantPlatformVe.AdminOperations.FailureDiagnosis`. More specific deterministic
validators and workflow boundaries take precedence over generic provider or
route outcomes. Recovered failures retain their underlying category but use
advisory severity and explicitly state that a later stored attempt succeeded.
Operator evidence lists name matching safe fields only; they never copy field
values, error messages, provider bodies, prompts, credentials, or customer
content. Recommended next actions are investigative guidance and do not execute
runtime mutations.

Phase 45 Sprint 8 adds a paid strict-schema route matrix runner:

```bash
mix openrouter.strict_schema_probe \
  --tenant-public-id ten_... \
  --routes openrouter/openai/gpt-oss-120b,openrouter/deepseek/deepseek-v4-flash,openrouter/google/gemini-3.1-flash-lite \
  --phase planner,final_answer \
  --healing both \
  --samples 2 \
  --max-live-attempts 24 \
  --daily-attempt-limit 1000

mix openrouter.strict_schema_probe \
  --tenant-public-id ten_... \
  --routes openrouter/openai/gpt-oss-120b,openrouter/deepseek/deepseek-v4-flash,openrouter/google/gemini-3.1-flash-lite \
  --phase planner,final_answer \
  --healing both \
  --samples 2 \
  --max-live-attempts 24 \
  --daily-attempt-limit 1000 \
  --execute \
  --format json > /tmp/openrouter-strict-schema-probe-phase45-sprint8.json
```

The runner is dry-run by default. Execute mode refuses to run when the planned
matrix exceeds `--max-live-attempts` or the tenant daily OpenRouter attempt
guard. Reports include only safe metadata: route id, phase, sample, healing
mode, strict request flags, plugin proof, selected OpenRouter provider,
finish reason, token counts, cost, latency/TPS, and failure classes.

Latest Phase 45 Sprint 8 paid matrix, captured on 2026-05-30 from the QA tenant
`ten_vg_12xwWFQ-My3oo`, used three paid OpenRouter routes, planner and
final-answer schemas, raw strict mode, and Response Healing mode:

- Report artifact:
  `/tmp/openrouter-strict-schema-probe-phase45-sprint8.json`
- Result: 24 planned probes, 24 executed probes, 24 passed probes.
- Raw strict success: 12/12.
- Healed strict success: 12/12.
- No `missing_message_content`, no `finish_reason=length`, and no strict schema
  failure labels were observed.
- Route summary:
  - `openrouter/google/gemini-3.1-flash-lite`: 8/8 passed, provider `Google`,
    average latency 2,632 ms, max latency 8,572 ms, average TPS 92.30.
  - `openrouter/deepseek/deepseek-v4-flash`: 8/8 passed, provider `Alibaba`,
    average latency 3,565 ms, max latency 5,705 ms, average TPS 71.37.
  - `openrouter/openai/gpt-oss-120b`: 8/8 passed, provider `DeepInfra`,
    average latency 10,403 ms, max latency 44,843 ms, average TPS 39.11.

Recommended ordered route for the next staging widget setting:

1. `openrouter/google/gemini-3.1-flash-lite`
2. `openrouter/deepseek/deepseek-v4-flash`
3. `openrouter/openai/gpt-oss-120b`

This recommendation is based on strict-schema success and practical throughput.
Keep `openai/gpt-oss-120b` as the slower high-capacity fallback rather than the
first route. Do not add provider deny rules from this run; all selected
providers passed strict planner and final-answer probes.

Phase 45 Sprint 10 deployed the cleanup work to staging and promoted that order
for tenant `ten_g6PuNsp2Cjaz4cpT`. The deployed staging matrix passed 12/12 paid
strict-schema attempts across the same three routes, planner/final-answer
phases, and raw/healed modes. Raw strict success was 6/6; healed strict success
was 6/6; no strict-schema failure labels were observed. The route summary was:

- `openrouter/google/gemini-3.1-flash-lite`: 4/4 passed, provider `Google`.
- `openrouter/deepseek/deepseek-v4-flash`: 4/4 passed, provider `Alibaba`.
- `openrouter/openai/gpt-oss-120b`: 4/4 passed, providers `DeepInfra` and
  `Novita`.

The staging widget workflow then completed one real storefront
`/turns/stream` interaction. Safe audit report
`chat_sess__9oGxgHRnm146i1WtZVi6y7P` showed strict planner JSON Schema flags,
`response_format`, `structured_outputs`, `provider.require_parameters`,
Response Healing plugin proof, selected provider `Google`, and
`hidden_model_fallback_count = 0`.

`xiaomi/mimo-v2.5` was checked against OpenRouter's public model metadata on
2026-05-30. It was not admitted because the model did not advertise the
`structured_outputs` request parameter required by the current strict route
contract. A follow-up direct OpenRouter curl confirmed the model is available:
a plain request returned HTTP 200 from provider `Xiaomi`, and a strict JSON
Schema request returned valid schema-shaped JSON when
`provider.require_parameters` was omitted. However, with
`provider.require_parameters=true`, OpenRouter returned HTTP 404/no eligible
endpoint for `response_format` JSON Schema requests, including the app-like
`response_format` + `structured_outputs` + Response Healing payload. Reconsider
MiMo only through a future route-admission sprint or after OpenRouter can
certify the full strict request parameter set for that model.

`minimax/minimax-m2.7` was validated with direct OpenRouter curl probes after
Phase 45 completion. OpenRouter metadata advertised `response_format`,
`structured_outputs`, `tools`, and `tool_choice`. App-shaped requests using
`models: ["minimax/minimax-m2.7"]`, `provider.require_parameters=true`,
Response Healing, and `structured_outputs=true` returned valid strict JSON
Schema. A native tool-orchestration request using `tools` and
`tool_choice="auto"` returned one `lookup_catalog` tool call with parsed
arguments. The route is admitted as a strict paid candidate. The next measured
staging order is:

1. `openrouter/deepseek/deepseek-v4-flash`
2. `openrouter/minimax/minimax-m2.7`
3. `openrouter/google/gemini-3.1-flash-lite`
4. Existing fallback routes, with `openrouter/openai/gpt-oss-120b` kept as the
   slower high-capacity fallback.

## Phase 46 Dynamic OpenRouter Catalog

Phase 46 replaces code-edit model admission with a global OpenRouter catalog.
The runtime no longer treats direct Cerebras routes as tenant-selectable product
routes; direct Cerebras remains a parity QA provider only when a future QA pass
explicitly asks for it. Tenant LLM routing reads from validated OpenRouter
catalog rows and serializes route ids as `openrouter/<model_id>`.

Model admission is intentionally stricter than metadata discovery. A new model
must pass:

- `metadata`: OpenRouter model and endpoint metadata is present, pricing and
  context fields are usable, and at least one endpoint satisfies the hard
  compatibility requirements.
- `strict_planner_schema`: the planner schema request succeeds with strict
  structured-output proof.
- `strict_final_answer_schema`: the final-answer schema request succeeds with
  strict structured-output proof.
- `native_tool`: the model can produce a native OpenRouter tool call using the
  app's bounded read-only tool shape.
- `real_workflow`: the app-owned planned workflow can complete with the model
  through the normal runtime path.

Sprint 9 clarifies gate ownership after staging QA showed that current models
can prove native tool calls and still loop during a full tool workflow. The
`native_tool` gate remains the required proof that a model can emit a tool call.
The default `real_workflow` gate proves planner and final-answer runtime phases
for the exact model with strict structured outputs and no hidden fallback
candidates. Full planner/tool/final runtime coverage remains part of staging
widget QA, and the validator can still request native-tool workflow orchestration
explicitly when a release needs that stricter probe.
If weighted provider ranking degrades because compatible endpoints lack complete
scoring metrics, validation still constrains OpenRouter to the compatible
endpoint slugs from metadata rather than admitting arbitrary fallback endpoints.

Validation persists only safe operator metadata: model id, state, attempt
count, step status, broad failure code, selected provider name, strict request
flags, ranking summary, and endpoint score components. It must not persist or
render raw prompts, raw provider responses, customer messages, credentials,
widget tokens, admin/integration tokens, or hidden reasoning.

Provider ranking has two current profiles:

- `none`: keep OpenRouter hard requirements but send no provider `order` or
  `only` list. This is the safe fallback when endpoint scores are missing.
- `weighted`: rank eligible endpoints by input price, output price, p90
  latency, and p90 throughput, then send OpenRouter provider `order` and `only`
  lists for the exact model. Eligible endpoints missing metrics are visible in
  admin but do not create a weighted order unless at least one endpoint is fully
  scored.

The runtime normalizes old provider strategy labels for compatibility:
`capability_only` maps to `none`, and `capability_throughput_price` maps to
`weighted`. Staging defaults to `OPENROUTER_PROVIDER_PROFILE=weighted`, but a
model with no scored endpoints degrades to `none` and records the degradation
in safe route metadata.

Operational guidance:

- Add, retry, disable, discard, and reorder OpenRouter models from the global
  **OpenRouter models** admin page.
- Keep tenant route settings limited to validated enabled OpenRouter catalog
  routes. The tenant UI must reject pending, failed, discarded, disabled,
  unknown, and removed direct Cerebras route ids.
- Use the provider ranking explanation to understand endpoint eligibility,
  score components, exclusions, and missing metrics. Do not add provider deny
  rules from a single ranking snapshot; deny rules still require repeated
  strict-contract failures and a rollback note.
- When a model is disabled or discarded, route cleanup should remove that route
  from tenant widget settings and emit only safe audit metadata.

### Phase 33 Structured-Output Contract Probe

Phase 33 adds a bounded probe for strict planner/final-answer schemas. Use it
when admin audit needs to prove whether a route actually receives
`response_format` with `json_schema.strict=true`, provider tools omitted, and
OpenRouter `provider.require_parameters=true`.

Dry-run without spending provider quota:

```bash
mix assistant.structured_probe --provider cerebras --schema planner
mix assistant.structured_probe --provider openrouter --schema final_answer --model openai/gpt-oss-120b
mix assistant.structured_probe --provider openrouter --schema all --model openai/gpt-oss-120b --matrix
```

Spend one live request only when quota is reserved:

```bash
mix assistant.structured_probe --provider cerebras --schema planner --execute
mix assistant.structured_probe --provider cerebras --schema planner --no-reasoning --execute
mix assistant.structured_probe --provider openrouter --schema final_answer --model openai/gpt-oss-120b --execute
```

The probe output is intentionally safe: status, provider/model, schema
name/hash/byte size, strict flag, `response_format`, `tools`,
`require_params`, reasoning settings, safe content/reasoning/refusal shape,
token counts, latency, response hash and byte count, error type, failure
category, and contract failure. It must not
print prompts, response text, provider payloads, API keys, widget tokens, or
hidden reasoning.

If a provider returns `invalid_json` or blank structured answer while the audit
proves strict structured output was requested, treat that route as a measured
provider conformance failure until a smaller schema/settings matrix proves
otherwise. If the audit shows `response_format=false`, `strict=false`,
`tools=true`, or OpenRouter `require_params=false`, fix routing/request
construction before blaming the model.

Latest Phase 33 staging live probe results from 2026-05-22 after Sprint 6:

- Cerebras `gpt-oss-120b` planner schema with `reasoning=medium/hidden` passed:
  strict schema proof present, tools omitted, 1,461 input tokens, 189 output
  tokens, 781 ms.
- Cerebras `gpt-oss-120b` final-answer schema with `reasoning=medium/hidden`
  passed: strict schema proof present, tools omitted, 790 input tokens, 167
  output tokens, 378 ms.
- A provider 2xx structured response with no message content and
  `finish_reason=length` is now classified as
  `contract=structured_output_truncated_no_content` /
  `structured_output_truncated`, and safe provider usage is copied into the
  failed attempt token columns when the provider body includes `usage`.
- Paid OpenRouter `openai/gpt-oss-120b` planner schema with
  `provider.require_parameters=true`, `response_format=true`, and tools
  omitted failed route admission with HTTP 404 and `route_admission_failed`.
- Paid OpenRouter `openai/gpt-oss-120b` final-answer schema failed the same
  way. Sprint 7 narrowed this from a credit problem to request-parameter route
  admission: the app sent `max_completion_tokens`, while OpenRouter's live
  `openai/gpt-oss-120b` endpoints advertise `max_tokens`. The adapter now
  serializes `max_tokens`, keeps `provider.require_parameters=true`, removes
  default paid-route `max_price` blockers, and uses a throughput preference for
  paid GPT-OSS 120B routing.
- Sprint 7 staging app-level probes then passed on paid OpenRouter
  `openai/gpt-oss-120b` with the real adapter, `response_format=true`,
  `strict=true`, `tools=false`, `provider.require_parameters=true`, and
  low/excluded reasoning. Planner used 1,735 input tokens, 175 output tokens,
  and 2,044 ms. Final answer used 862 input tokens, 76 output tokens, and
  2,240 ms. The model is now strict-approved in the catalog for the planned
  answer workflow.
- Sprint 7 final staging QA raised the normal LLM/provider output budget from
  the old `500` diagnostic ceiling to `2,000` tokens after the first real
  complex catalog turn proved both providers could otherwise hit the cap. After
  deploying `eb0b3fe`, the same widget-turn backend workflow passed on both
  providers:
  - Cerebras `gpt-oss-120b`: greeting planner-only attempt `572`; catalog
    planner attempt `573`, tool evidence count `5`, final-answer attempt `574`.
  - OpenRouter `openai/gpt-oss-120b`: greeting planner-only attempt `575`;
    catalog planner attempt `576`, tool evidence count `5`, final-answer
    attempt `577`.
  - All attempts succeeded with strict structured-output proof. OpenRouter
    attempts kept `provider.require_parameters=true`; no retries or failed
    attempts were observed.
- Phase 45 Sprint 8 route-matrix results supersede the older single-route
  OpenRouter strict probe notes above for ordered route selection. Use the
  matrix runner when comparing raw strict and healed strict behavior across
  paid candidate routes.

## Phase 22 Assistant Evaluation

The default operator harness runs `6` assistant-turn cases:

- `3` prompt families: discovery, comparison, fallback.
- `2` workflow modes: direct baseline and niche planned workflow.
- `1` safe staging route by default: `cerebras/gpt-oss-120b`.

With non-native routes, `planned_tool_answer` uses one planner request and one
final-answer request. Supported native OpenRouter routes can add server-side
tool evidence, an `evidence_review` planner request, and, only when the cap or
evidence ambiguity requires it, a `terminal_decision` planner request.
`WorkflowState` carries the safe phase handoff. Reserve provider budget from the
fixed Phase 47 workflow ceiling rather than assuming server-side tools are free.
Larger authorized runs may expand the matrix to at least `30` bounded Cerebras
requests when staging capacity allows. The command is dry-run by default and
refuses to execute if semantic RAG is unhealthy, tenant expertise is not
enabled, an unknown route is supplied, or the configured daily attempt budget
cannot cover the worst-case request ceiling.

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 30

mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 30 \
  --execute
```

Harness output stays compact: safe attempt IDs, workflow contract, route,
duration, token totals, status, rubric flags, and bounded route diagnostics
when tenant-route mode is used. The rubric keeps fixed categorical checks for
grounding, niche fit, clarification quality, unsupported-claim avoidance,
read-only compliance, plain-text compliance, and helpful fallback behavior
without printing raw prompts or assistant answers.

Phase 47 corpus reports also include bounded workflow guardrail fields for
planned native-tool turns: `query_fitness_review`,
`workflow_bound_compliance`, `planner_stages`, `evidence_judgements`,
`query_revision_count`, `server_retrieval_statuses`,
`max_planner_attempts_used`, and `max_tool_round_count`. Use these fields to
confirm that five broad RAG results do not automatically become answer-ready
evidence and that any second tool attempt came from a materially revised query.
Phase 47 also records provider-reported usage/cost separately from local
estimates. Sprint 15 route diagnostics aggregate safe route index/count, route
id or model, success/failure counts, timeout/fallback counts, token totals, and
provider actual cost micros so route health and cost can be audited without
raw prompts, provider payloads, credentials, or customer messages.
Phase 49 adds `attempt_runtime_review` to the same report family so retry
policy, same-route retry decisions, ordered-route fallback decisions, strict
response-format attempts, tool-call attempts, and AgentMemory reasoning attempts
can be audited together without exposing prompt or provider payload data.

## Phase 6 Boundary Rules

- Use platform-owned structs for requests, messages, responses, usage, errors, retries, and attempts.
- Keep LangChain/provider structs inside `AgenticAssistantPlatformVe.LLM` adapters.
- Store LLM attempt metadata, not raw prompts or raw provider payloads.
- Retry only typed transient errors with the same compact request.
- Keep fake provider responses Spanish-first, Venezuela-aware, e-commerce support oriented, and explicit about missing live facts.
