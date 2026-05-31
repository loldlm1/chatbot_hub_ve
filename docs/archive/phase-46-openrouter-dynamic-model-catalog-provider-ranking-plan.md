# Plan: Phase 46 OpenRouter Dynamic Model Catalog And Provider Ranking

**Generated**: 2026-05-31
**Estimated Complexity**: High
**Status**: Complete

## Overview

Phase 46 turns OpenRouter model admission from a code-edit workflow into an
admin-managed, audited, automated workflow.

The current app still keeps OpenRouter models in static `ModelCatalog` and
`RouteCatalog` maps. Adding or removing one model requires code edits,
migrations for legacy `live_llm_model` constraints, tests, staging deploys, and
manual curl/widget QA. That made Phase 45 reliable, but it is too slow and too
easy to audit incorrectly as the model list grows.

This phase introduces a global platform-level OpenRouter model catalog. Admins
can add an OpenRouter model id once, the backend fetches OpenRouter model and
endpoint metadata, runs the full live validation gate, and only promotes the
model to `validated` when it passes every hard rule. Tenant LLM routing then
consumes only validated enabled OpenRouter routes. Each tenant can still keep an
independent ordered route list, but the available route set comes from the
global validated catalog and the default order comes from the global catalog
ordering view.

This phase also removes the Cerebras integration path. The live provider surface
becomes OpenRouter-only, which simplifies routing, request-shape auditing,
tenant settings, config, tests, and model admission.

## Product Decisions

- The OpenRouter model catalog is global/platform-level, not tenant-specific.
- Tenant pages consume validated routes only. They do not add or validate global
  models.
- Model validation runs asynchronously through Oban and is visible through a
  clear state machine.
- A model is selectable by tenants only when it is `validated` and enabled.
- Failed or discarded models are not shown in tenant ordered-model controls.
- Failed validation can be retried from the global model page while retry count
  is below three. After the third failed validation run, the model becomes
  `discarded`.
- The promotion gate is fully automated. There is no manual "force validate"
  path in this phase.
- Removing a validated model disables it for new tenant selection and enqueues an
  automated cleanup that removes it from tenant route lists, replacing empty
  route lists with the global default route order.
- Provider ranking has only two admin/runtime profiles:
  - `none`: send OpenRouter hard rules, but no backend-computed provider order.
  - `weighted`: compute eligible provider endpoint order in the app and send it
    to OpenRouter.
- Cerebras removal is a dedicated sprint because it touches config, provider
  modules, routing, tests, migrations, and tenant settings.

## Current Codebase Findings

- `ChatbotHubVe.LLM.ModelCatalog` is a static module map of allowed models,
  pricing, route status, route type, and capabilities.
- `ChatbotHubVe.LLM.RouteCatalog` is a static module map of provider-prefixed
  route ids, including both OpenRouter and `cerebras/gpt-oss-120b`.
- `Widget.Settings` validates `live_llm_routes` against
  `RouteCatalog.route_ids/0`, so tenant routing cannot currently consume a
  runtime DB catalog.
- `widget_settings.live_llm_model` remains as a legacy mirror field with a DB
  check constraint, so each new model currently requires a migration.
- Existing probes are reusable foundations:
  - `ChatbotHubVe.Operations.ModelAudit`
  - `ChatbotHubVe.Operations.OpenRouterCapabilityProbe`
  - `ChatbotHubVe.Operations.OpenRouterStrictSchemaProbe`
  - `ChatbotHubVe.Operations.StrictSchemaReport`
- Cerebras is still wired through:
  - `config/config.exs`
  - `config/runtime.exs`
  - `ChatbotHubVe.LLM.Router`
  - `ChatbotHubVe.LLM.RouteCatalog`
  - `ChatbotHubVe.LLM.ModelCatalog`
  - `ChatbotHubVe.LLM.LiveCerebras`
  - `ChatbotHubVe.LLM.Providers.Cerebras`
  - `ChatbotHubVe.LLM.Providers.Cerebras.RequestBuilder`
  - `ChatbotHubVe.LLM.Providers.Cerebras.RuntimeConfig`
  - structured-output contract metadata
  - provider tests
  - old migration constraints and defaults

## Current OpenRouter Documentation Inputs

OpenRouter model and endpoint metadata supports this plan:

- `GET /api/v1/models` returns model ids, names, pricing, context length,
  supported parameters, and model details links.
- `GET /api/v1/models/:author/:slug/endpoints` returns endpoints for a model.
- Endpoint metadata can include provider name, provider tag/slug, pricing,
  supported parameters, quantization, context limits, status, latency
  percentiles, throughput percentiles, and uptime fields.
- Structured outputs require `response_format.type = "json_schema"` and should
  use `json_schema.strict = true`.
- OpenRouter recommends checking supported parameters and using
  `provider.require_parameters = true` so incompatible providers are not routed.
- Provider routing supports `order`, `only`, `ignore`, `allow_fallbacks`,
  `require_parameters`, `sort`, `preferred_min_throughput`, and
  `preferred_max_latency`.
- When `order` or `sort` is set, OpenRouter disables its default load-balancing
  strategy and tries providers in order.
- Response Healing only applies to non-streaming requests with
  `response_format` using `json_schema` or `json_object`, and it still cannot
  repair all failures, especially truncation.

Official references:

- OpenRouter models API:
  `https://openrouter.ai/docs/api/api-reference/models/get-models`
- OpenRouter model endpoints API:
  `https://openrouter.ai/docs/api/api-reference/endpoints/list-endpoints`
- OpenRouter endpoint metadata example:
  `https://openrouter.ai/docs/api/api-reference/endpoints/list-endpoints-zdr`
- OpenRouter provider routing:
  `https://openrouter.ai/docs/guides/routing/provider-selection/`
- OpenRouter structured outputs:
  `https://openrouter.ai/docs/guides/features/structured-outputs`
- OpenRouter Response Healing:
  `https://openrouter.ai/docs/guides/features/plugins/response-healing`

## Target State

### Global Model States

```text
pending_validation
  -> validating
  -> validated
  -> disabled

validating
  -> validation_failed   retry_count < 3
  -> discarded           retry_count >= 3

validation_failed
  -> validating          retry button, retry_count < 3
  -> discarded           retry_count >= 3
```

Only `validated` and enabled models appear in tenant LLM routing controls.
`validation_failed`, `discarded`, and `disabled` models can appear on the global
admin catalog page when the operator enables the relevant filters, but they are
not tenant-selectable.

### Validation Gate

Every added model must pass this automated gate before promotion:

1. Metadata gate:
   - OpenRouter `/models` contains the model id.
   - OpenRouter endpoint metadata is fetched.
   - At least one endpoint supports the app's hard parameters:
     `reasoning`, `tools`, `tool_choice`, `structured_outputs`, and
     `response_format`.
   - The model is text-compatible and has usable pricing/context metadata.
2. Strict planner schema gate:
   - One real OpenRouter non-streaming planner schema call succeeds.
   - Request sends strict `json_schema`, `structured_outputs: true`,
     `provider.require_parameters: true`, and Response Healing.
3. Strict final-answer schema gate:
   - One real OpenRouter non-streaming final-answer schema call succeeds.
   - Request sends the same strict OpenRouter flags and Response Healing.
4. Native tool gate:
   - One real OpenRouter tool call succeeds with `tools` sent and
     `tool_choice: "auto"`.
   - The selected provider is one of the compatible endpoint providers.
5. Real workflow gate:
   - One real planned-answer workflow turn runs against a validation tenant or
     validation scope with the candidate model as the only route.
   - The turn completes without widget retry/error state.
   - By default, the strict-schema report confirms planner and final-answer
     phases used the candidate route, used OpenRouter hard rules, sent strict
     structured outputs, and had zero hidden model fallback candidates.
   - Full planner/tool-orchestrator/final-answer workflow validation remains
     available through an explicit validator option when a release needs the
     stricter native-tool orchestration probe.

If any step fails, the model transitions to `validation_failed` with a safe
failure code and safe operator message. Raw prompts, raw customer text, raw
provider bodies, API keys, widget tokens, and hidden reasoning are never stored
or rendered.

### Provider Ranking Profile

The app should not rely on OpenRouter's single-axis provider `sort` for the
weighted profile because the desired score combines pricing, latency, and
throughput.

Use a backend-computed weighted score over compatible endpoints:

```text
target_input_price_per_million = 0.10 USD
target_output_price_per_million = 0.10 USD
target_latency_p90_seconds = 0.50
target_throughput_p90_tps = 30

input_price_score =
  clamp(target_input_price_per_million / actual_input_price_per_million, 0, 1)

output_price_score =
  clamp(target_output_price_per_million / actual_output_price_per_million, 0, 1)

latency_score =
  clamp(target_latency_p90_seconds / actual_latency_p90_seconds, 0, 1)

throughput_score =
  clamp(actual_throughput_p90_tps / target_throughput_p90_tps, 0, 1)

weighted_score =
  100 * (
    input_price_score * 0.25 +
    output_price_score * 0.25 +
    latency_score * 0.10 +
    throughput_score * 0.40
  )
```

Rationale:

- Lower input and output price is better, so price scores use inverted ratios.
- Lower latency is better, so latency uses an inverted ratio.
- Higher throughput is better, so throughput uses a direct ratio.
- Throughput gets the highest weight because current widget failures are often
  dominated by slow token generation and multi-phase workflow time.
- Input and output price together still carry 50 percent of the score so cheap
  providers remain favored when performance is similar.
- Latency is kept at 10 percent because it is not the same as total wall time or
  tokens per second; it should influence ranking without dominating it.

For `weighted`, the runtime should:

- Filter endpoint rows to eligible providers for the request's hard rules.
- Exclude endpoints with clearly bad status values when OpenRouter metadata
  marks an endpoint unhealthy.
- Compute the score using p90 latency and p90 throughput where available.
- Sort provider endpoint slugs descending by score.
- Send OpenRouter provider preferences with:
  - `require_parameters: true`
  - `data_collection: "deny"`
  - `order: [provider_slug_1, provider_slug_2, ...]`
  - `only: [same eligible provider slugs]`
  - `allow_fallbacks: true`
- If no eligible scored endpoints exist, fall back to the `none` profile instead
  of blocking all traffic.

For `none`, the runtime should still send:

- `require_parameters: true`
- `data_collection: "deny"`
- `allow_fallbacks: true`

It should not send backend-computed `order`, `only`, or `sort`.

## Prerequisites

- Staging has `OPENROUTER_API_KEY` configured.
- Oban is available for durable validation and cleanup jobs.
- A validation tenant or validation scope exists with semantic catalog data ready
  enough to force planner + tool workflow behavior.
- Existing Phase 45 strict-schema audit tables and reports remain available.
- Admin authentication remains required for all catalog and tenant routing pages.

## Sprint 1: Remove Cerebras And Establish OpenRouter-Only Runtime

**Goal**: Make OpenRouter the only live LLM provider before introducing dynamic
catalog complexity.

**Demo/Validation**:

- App compiles without Cerebras modules or config.
- Existing OpenRouter fake/provider tests pass.
- Existing tenant LLM routing still works with current static OpenRouter routes.
- Any existing `cerebras/...` tenant route is rewritten to the default
  OpenRouter route.

### Task 1.1: Remove Cerebras From Runtime Config

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - deployment env docs, if present
- **Description**: Remove Cerebras provider mappings, runtime config parsing,
  default model config, provider pacer config, and `CEREBRAS_API_KEY` handling.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - `Application.get_env(:chatbot_hub_ve, :llm)[:providers]` contains
    OpenRouter and fake/test providers only.
  - No runtime config references `CEREBRAS_API_KEY`.
- **Validation**:
  - `mix compile --warnings-as-errors`
  - focused config/runtime tests if present.

### Task 1.2: Delete Cerebras Provider Modules And Tests

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras/request_builder.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras/runtime_config.ex`
  - `lib/chatbot_hub_ve/llm/live_cerebras.ex`
  - `test/chatbot_hub_ve/llm/providers/cerebras*.exs`
- **Description**: Remove the Cerebras provider implementation and tests instead
  of leaving dead code paths.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - No active code references `ChatbotHubVe.LLM.Providers.Cerebras`.
  - No active code references `ChatbotHubVe.LLM.LiveCerebras`.
- **Validation**:
  - `rg "Cerebras|cerebras" lib test config` only returns archived docs or
    intentionally updated migration history.

### Task 1.3: Simplify Router And Structured Output Contract

- **Location**:
  - `lib/chatbot_hub_ve/llm/router.ex`
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `test/chatbot_hub_ve/llm/structured_output_contract_test.exs`
  - `test/chatbot_hub_ve/llm/router_test.exs`
- **Description**: Remove Cerebras-specific provider detection,
  max-token config, reasoning metadata, and response-format conversion branches.
- **Dependencies**: Tasks 1.1-1.2.
- **Acceptance Criteria**:
  - Router still supports fake/test provider injection and OpenRouter.
  - Structured-output contract reports OpenRouter hard-rule metadata without
    Cerebras conditionals.
- **Validation**:
  - Focused router and structured-output tests.

### Task 1.4: Remove Cerebras From Static Catalogs And Tenant Constraints

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `priv/repo/migrations/*phase46*_remove_cerebras*.exs`
  - `test/chatbot_hub_ve/llm/model_catalog_test.exs`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Remove `cerebras/gpt-oss-120b` routes and the Cerebras
  `gpt-oss-120b` model entry. Add a migration that rewrites any existing
  Cerebras route/model values to the default OpenRouter route before rebuilding
  constraints.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - Static route list contains OpenRouter route ids only.
  - Existing tenant settings cannot retain a Cerebras live route.
  - Rollback is either reversible or explicitly documented as development-only.
- **Validation**:
  - Focused catalog/widget tests.
  - `mix precommit`.

## Sprint 2: Persist Global OpenRouter Model Catalog

**Goal**: Add DB-backed global OpenRouter model and provider endpoint records
without switching tenant routing to them yet.

**Demo/Validation**:

- Current validated OpenRouter routes are seeded into DB.
- Admin-safe context functions can list validated models and route ids.
- No runtime behavior changes yet.

### Task 2.1: Add OpenRouter Catalog Schemas And Migration

- **Location**:
  - `lib/chatbot_hub_ve/llm/open_router_model.ex`
  - `lib/chatbot_hub_ve/llm/open_router_provider_endpoint.ex`
  - `lib/chatbot_hub_ve/llm/open_router_model_validation_run.ex`
  - `priv/repo/migrations/*create_openrouter_model_catalog*.exs`
- **Description**: Create persisted model, endpoint, and validation run tables.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Models are unique by OpenRouter model id.
  - Route id is derived as `openrouter/#{model_id}`.
  - Status is constrained to the state machine values.
  - Endpoint rows store provider slug/tag, provider name, pricing, supported
    parameters, context limits, status, latency/throughput percentiles, uptime,
    score, eligibility, and safe raw metadata hash or sanitized snapshot.
  - Validation runs store attempt number, status, step summaries, safe failure
    code/message, started/completed timestamps, and linked chat session id when
    applicable.
- **Validation**:
  - Migration review for locks/defaults.
  - Schema changeset tests.

### Task 2.2: Add LLM Catalog Context

- **Location**:
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
  - `test/chatbot_hub_ve/llm/open_router_catalog_test.exs`
- **Description**: Add context functions for adding models, disabling models,
  retrying validation, listing validated models, listing tenant-selectable route
  ids, and computing default route order.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - `add_model/2` creates `pending_validation`.
  - Duplicate adds are idempotent and do not reset validation history.
  - `validated_route_ids/0` returns enabled validated OpenRouter route ids only.
  - `default_route_ids/0` returns validated enabled route ids sorted by global
    catalog position.
- **Validation**:
  - Context tests covering all state transitions except live validation.

### Task 2.3: Seed Existing Validated OpenRouter Models

- **Location**:
  - `priv/repo/migrations/*seed_initial_openrouter_models*.exs` or
    `priv/repo/seeds.exs` plus release task, depending local convention
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
- **Description**: Seed the current strict-approved OpenRouter routes as
  validated records with known pricing/capability snapshots.
- **Dependencies**: Tasks 2.1-2.2.
- **Acceptance Criteria**:
  - Current deployed route order can be represented in DB.
  - Seed is idempotent.
  - Static catalog remains as compatibility data only until Sprint 6.
- **Validation**:
  - Migration/seed test or repo test.

## Sprint 3: OpenRouter Metadata Sync And Weighted Provider Ranking

**Goal**: Fetch OpenRouter model/endpoint metadata and compute ranked eligible
provider endpoint order.

**Demo/Validation**:

- A model can sync endpoint metadata through a Bypass-backed test.
- Compatible endpoints receive deterministic weighted scores.
- Provider policy builder can emit `none` and `weighted` profiles.

### Task 3.1: Add OpenRouter Metadata Client

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/metadata_client.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/metadata_client_test.exs`
- **Description**: Add a Req-based client for `/models` and
  `/models/:author/:slug/endpoints`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Uses configured OpenRouter base URL and API key where required.
  - Uses bounded receive timeout and `http_errors: :return`.
  - Returns safe errors for not found, HTTP errors, invalid payloads, and
    transport errors.
  - Does not log or expose API keys.
- **Validation**:
  - Bypass tests for success, 404, 500, timeout/transport, and invalid payload.

### Task 3.2: Normalize Model And Endpoint Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/open_router_metadata.ex`
  - `test/chatbot_hub_ve/llm/open_router_metadata_test.exs`
- **Description**: Normalize OpenRouter payloads into internal structs/maps with
  numeric prices, supported-parameter sets, provider slug/tag, latency p90,
  throughput p90, uptime, status, context limits, and safe labels.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Pricing strings convert to USD per million tokens.
  - Missing metrics are represented as nil without crashing.
  - Required hard parameters are compared case-sensitively against OpenRouter
    supported-parameter names.
  - Endpoint eligibility reason is explicit.
- **Validation**:
  - Unit tests for complete and partial payloads.

### Task 3.3: Implement Weighted Provider Scoring

- **Location**:
  - `lib/chatbot_hub_ve/llm/open_router_provider_ranking.ex`
  - `test/chatbot_hub_ve/llm/open_router_provider_ranking_test.exs`
- **Description**: Implement `none` and `weighted` profiles and the target-ratio
  score formula.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Exact target metrics score 100.
  - Cheaper/faster/higher-throughput endpoints cap each component at 1.0.
  - Missing metrics append endpoint after fully scored endpoints unless no
    scored endpoints exist.
  - Ineligible endpoints are not included in weighted `order` or `only`.
  - Score explanation is stored for admin audit.
- **Validation**:
  - Unit tests with deterministic endpoint fixtures.

### Task 3.4: Integrate Ranking With OpenRouter Provider Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `test/chatbot_hub_ve/llm/live_open_router_test.exs`
- **Description**: Replace existing provider strategy names with the two
  profiles and allow `weighted` policies to send `order` and `only` when a
  model has eligible endpoint rankings.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Runtime provider profiles are exactly `none` and `weighted`.
  - `none` sends hard rules but no `order`, `only`, or `sort`.
  - `weighted` sends `order` and `only` when ranked endpoints exist.
  - If no ranked endpoints exist, `weighted` degrades to `none` safely.
  - Internal score metadata is not sent to OpenRouter.
- **Validation**:
  - Request-builder tests for both profiles.

## Sprint 4: Automated Model Validation Gate

**Goal**: Add the Oban-backed validation workflow that promotes only models that
pass the full automated gate.

**Demo/Validation**:

- Adding a model enqueues validation.
- Validation records each step and safe failure reason.
- A model cannot become `validated` unless every gate passes.
- Failed validation can be retried up to three total attempts.

### Task 4.1: Add Validation Worker And State Transitions

- **Location**:
  - `lib/chatbot_hub_ve/workers/open_router_model_validation_worker.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
  - `test/chatbot_hub_ve/workers/open_router_model_validation_worker_test.exs`
- **Description**: Add Oban worker orchestration for model validation runs and
  atomic state transitions.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Worker claims only `pending_validation` or retryable `validation_failed`
    models.
  - Attempt count is incremented safely.
  - Failure before attempt three leaves model `validation_failed`.
  - Failure on attempt three marks model `discarded`.
  - Success marks model `validated`, stores `validated_at`, and persists latest
    endpoint rankings.
- **Validation**:
  - Worker tests with fake validation steps.

### Task 4.2: Implement Metadata Gate Step

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Fetch and persist OpenRouter metadata, endpoint rows, and
  compatibility/eligibility summary.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Missing model id fails with clear safe message.
  - No endpoint supporting required hard parameters fails.
  - Successful metadata sync stores endpoint ranking inputs.
- **Validation**:
  - Bypass tests with supported and unsupported endpoint payloads.

### Task 4.3: Implement Strict Planner And Final Schema Steps

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `lib/chatbot_hub_ve/operations/open_router_strict_schema_probe.ex`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Reuse or extract the strict schema probe so validation can
  run one planner sample and one final-answer sample for the candidate route.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Both steps send strict JSON Schema, `structured_outputs`, Response Healing,
    and `provider.require_parameters`.
  - Failure stores safe strict-schema category and selected provider metadata.
  - Raw prompt and provider body are not stored in validation records.
- **Validation**:
  - Unit tests with fake LLM provider.
  - Bypass/request-builder tests for request shape.

### Task 4.4: Implement Native Tool Gate Step

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `lib/chatbot_hub_ve/operations/open_router_capability_probe.ex`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Run a tool-call validation step with `tools` and
  `tool_choice: "auto"` against the candidate model.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Tool-call count must be greater than zero.
  - Request must include `provider.require_parameters`.
  - Selected provider must be in the compatible endpoint list when provider
    metadata is available.
- **Validation**:
  - Fake provider tests for pass/fail.

### Task 4.5: Implement Real Workflow Gate Step

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Run one real planned-answer workflow turn using a validation
  tenant/scope and the candidate model as the only route. Then assert the safe
  strict-schema report.
- **Dependencies**: Task 4.4.
- **Acceptance Criteria**:
  - Turn completes successfully.
  - Report includes planner, tool_orchestrator, and final_answer phases.
  - Candidate route is used for all required phases.
  - Hidden model fallback count is zero.
  - The model is rejected if it loops through native tools until
    `max_native_tool_rounds` is exceeded.
- **Validation**:
  - Integration-style tests with fake provider attempts and fake tool results.
  - Staging operator-triggered validation run for one known validated model
    before enabling unattended automatic promotion in staging.

## Sprint 5: Global Admin OpenRouter Models UI

**Goal**: Add a dedicated admin UI to add, remove, validate, retry, inspect, and
order global OpenRouter models.

**Demo/Validation**:

- Admin can add a model id.
- Model enters `pending_validation` or `validating`.
- Validated models can be globally ordered.
- Failed models show clear safe reason and retry button when eligible.
- Tenant pages still do not show non-validated models.

### Task 5.1: Add Admin Route And LiveView

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/live/admin/open_router_models_live/index.ex`
  - `test/chatbot_hub_ve_web/live/admin/open_router_models_live_test.exs`
- **Description**: Add `/admin/openrouter-models` inside the authenticated admin
  live session.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Page is admin-authenticated.
  - Page lists validated models by default.
  - Filters allow viewing validating, failed, discarded, and disabled records.
  - No raw validation payloads are rendered.
- **Validation**:
  - LiveView auth and rendering tests.

### Task 5.2: Add Model Create Form

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/open_router_models_live/index.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
- **Description**: Add a compact form for OpenRouter model id and optional label.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Accepts ids like `vendor/model-name` and rejects provider-prefixed route ids
    like `openrouter/vendor/model-name`.
  - Creates `pending_validation`.
  - Enqueues validation.
  - Duplicate submit shows existing state instead of creating duplicates.
- **Validation**:
  - LiveView form tests.

### Task 5.3: Add Validation State, Retry, And Discard Actions

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/open_router_models_live/index.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
- **Description**: Render validation state, step summaries, safe failure message,
  retry count, retry button, and discard/disable actions.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Retry is shown only for `validation_failed` records with fewer than three
    attempts.
  - Retry enqueues a new worker job.
  - After three failures, retry is hidden and state is `discarded`.
  - Disabled/discarded models are hidden from tenant routing.
- **Validation**:
  - LiveView tests for state-specific controls.

### Task 5.4: Add Global Default Route Ordering Controls

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/open_router_models_live/index.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
- **Description**: Allow admins to reorder validated enabled models. This order
  becomes the default tenant route order.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Reorder persists without changing validation status.
  - Only validated enabled models can be ordered.
  - Order changes are audit logged.
- **Validation**:
  - Context and LiveView reorder tests.

### Task 5.5: Add Browser QA For Admin Catalog

- **Location**:
  - `.qa/web/tests/admin-openrouter-models.spec.mjs`
- **Description**: Add a compact Playwright smoke for the new admin page.
- **Dependencies**: Tasks 5.1-5.4.
- **Acceptance Criteria**:
  - Desktop and one mobile viewport render without overlapping controls.
  - Add form, filters, retry/disabled states, and ordering controls are visible.
- **Validation**:
  - Existing `.qa/web` Chromium command with compact output.

## Sprint 6: Tenant Routing Consumes Validated Catalog

**Goal**: Replace static route validation with DB-backed validated OpenRouter
routes and global default route ordering.

**Demo/Validation**:

- Tenant LLM routing page shows only validated enabled OpenRouter routes.
- New tenants receive the current global default route order.
- Existing tenants with removed/disabled routes are automatically cleaned up.
- Runtime attempts use DB-validated route ids.

### Task 6.1: Introduce Dynamic Route Catalog Facade

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Make `RouteCatalog` resolve OpenRouter route ids through the
  DB-backed validated catalog while keeping a narrow compatibility API for tests.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - `fetch/1` resolves validated enabled `openrouter/#{model_id}` routes.
  - Non-validated, disabled, discarded, or unknown route ids are rejected.
  - Route attrs still emit one primary candidate per route.
  - OpenRouter candidates still send `models: [model_id]`.
- **Validation**:
  - Route catalog tests for validated, disabled, discarded, and unknown routes.

### Task 6.2: Update Widget Settings Validation

- **Location**:
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Move dynamic route validation into context-aware widget
  changesets or context validation, because a static schema module cannot safely
  know the DB catalog.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Tenant LLM routes validate against enabled validated route ids.
  - Max route cap remains 10.
  - Duplicate route ids are deduped.
  - Invalid submitted textarea content is preserved for admin correction.
  - Non-validated models cannot be persisted.
- **Validation**:
  - Focused Widget tests.

### Task 6.3: Remove Legacy `live_llm_model` Mirror Field

- **Location**:
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - `priv/repo/migrations/*remove_live_llm_model_mirror*.exs`
  - tests referencing `live_llm_model`
- **Description**: Drop the legacy mirror field and its static check constraint
  so dynamic model admission no longer requires migrations.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Runtime uses `live_llm_routes` as the single source of truth.
  - All code/tests stop reading or writing `live_llm_model`.
  - DB no longer has a static model whitelist constraint.
- **Validation**:
  - Migration test/review.
  - Focused Widget and admin tests.

### Task 6.4: Update Tenant LLM Routing UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Keep the tenant routing form focused on tenant-specific
  route ordering, but source available options/help from validated enabled
  OpenRouter models.
- **Dependencies**: Tasks 6.1-6.3.
- **Acceptance Criteria**:
  - Tenant page shows only validated enabled models as available route ids.
  - Disabled routes that are still selected before cleanup are labeled as
    disabled and scheduled for cleanup, not offered as selectable options.
  - Save rejects failed/discarded/unknown route ids.
  - Copy clarifies that global model admission happens on the OpenRouter Models
    page.
- **Validation**:
  - LiveView tests for valid save, invalid rejected route, disabled selected
    route, and copy.

### Task 6.5: Add Automated Tenant Route Cleanup

- **Location**:
  - `lib/chatbot_hub_ve/workers/open_router_route_cleanup_worker.ex`
  - `lib/chatbot_hub_ve/llm/open_router_catalog.ex`
  - `test/chatbot_hub_ve/workers/open_router_route_cleanup_worker_test.exs`
- **Description**: When a validated model is disabled/removed, enqueue cleanup
  to remove its route id from tenant settings. Empty tenant route lists are
  replaced by the global default route order.
- **Dependencies**: Tasks 6.1-6.4.
- **Acceptance Criteria**:
  - Cleanup is tenant-scoped per update and audit logged.
  - Route order is preserved for remaining routes.
  - Empty route lists receive validated global defaults.
  - Cleanup is idempotent.
- **Validation**:
  - Worker tests with multiple tenant settings.

## Sprint 7: Validation Observability, Audits, And Admin Safety

**Goal**: Make model admission and provider ranking auditable without exposing
secrets or raw prompt/provider data.

**Demo/Validation**:

- Admin can inspect why a model passed or failed.
- Provider ranking inputs and scores are explainable.
- Audit events exist for add, validation success/failure, retry, disable, and
  tenant cleanup.

### Task 7.1: Add Safe Validation Report View Model

- **Location**:
  - `lib/chatbot_hub_ve/llm/open_router_validation_report.ex`
  - `test/chatbot_hub_ve/llm/open_router_validation_report_test.exs`
- **Description**: Build a safe report projection for validation runs and steps.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Report includes model id, status, attempt count, step statuses, selected
    provider names, strict flags, provider ranking score summary, and failure
    code.
  - Report excludes raw prompts, raw provider bodies, raw message content,
    credentials, widget tokens, and hidden reasoning.
- **Validation**:
  - Unit tests asserting sensitive strings are absent.

### Task 7.2: Add Admin Audit Events

- **Location**:
  - `lib/chatbot_hub_ve/audit*`
  - `lib/chatbot_hub_ve_web/admin_audit.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Record audit events for global model add, validation started,
  validation succeeded, validation failed, retry, disable, reorder, and route
  cleanup.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Events include safe model id and state changes.
  - Events do not include raw prompts/provider responses.
- **Validation**:
  - Audit tests.

### Task 7.3: Add Provider Ranking Explanation UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/open_router_models_live/index.ex`
  - `.qa/web/tests/admin-openrouter-models.spec.mjs`
- **Description**: Show endpoint eligibility, provider order, score components,
  and why endpoints were excluded.
- **Dependencies**: Tasks 7.1-7.2.
- **Acceptance Criteria**:
  - Admin can see which providers are eligible under hard rules.
  - Admin can see score components without raw endpoint payload dumps.
  - Missing metrics are clearly marked.
- **Validation**:
  - LiveView tests and compact browser QA.

## Sprint 8: Staging Rollout And End-To-End Validation

**Goal**: Deploy Phase 46 to staging, validate model admission end to end, and
update current docs/roadmap.

**Demo/Validation**:

- Staging deploy succeeds.
- Migrations apply.
- One known-good model can be revalidated automatically.
- One known-bad or likely-problematic model fails with a clear safe reason.
- Tenant route UI shows validated models only.
- Real widget workflow still succeeds with the final route order.

### Task 8.1: Add Release And Migration Runbook Updates

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document the new model admission workflow, provider ranking
  profile, and Cerebras removal.
- **Dependencies**: Sprints 1-7.
- **Acceptance Criteria**:
  - Docs explain how to add, validate, retry, disable, and clean up a model.
  - Docs explain `none` vs `weighted`.
  - Docs state that tenants consume validated OpenRouter models only.
- **Validation**:
  - Proofread docs and verify paths/commands.

### Task 8.2: Deploy To Staging And Apply Migrations

- **Location**:
  - Kamal staging deployment
- **Description**: Deploy the branch to staging and run migrations using the
  documented path.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Staging health endpoint returns OK.
  - Running container image matches latest commit.
  - Catalog seed exists in staging DB.
- **Validation**:
  - `curl /up`
  - `kamal app details -d staging`
  - safe DB eval for catalog counts and default route order.

### Task 8.3: Staging Model Admission QA

- **Location**:
  - Admin OpenRouter Models page
  - validation worker
  - strict schema reports
- **Description**: Add or retry a known-good model and confirm it transitions to
  `validated`. Add or retry a known-problematic model and confirm it fails or
  discards with safe reason.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Successful validation report includes all five gates.
  - Failed validation report shows the failing gate and safe reason.
  - Retry limit works.
- **Validation**:
  - Safe validation report output.
  - Admin browser QA.

### Task 8.4: Staging Tenant Routing And Widget QA

- **Location**:
  - Tenant LLM routing page
  - storefront widget
- **Description**: Confirm tenant routing uses only validated models, then run
  one real widget turn with the final ordered routes.
- **Dependencies**: Task 8.3.
- **Acceptance Criteria**:
  - Tenant route save rejects non-validated route ids.
  - Widget turn completes with planner/tool/final phases.
  - Strict-schema report shows zero hidden model fallback candidates.
- **Validation**:
  - Compact Playwright admin smoke.
  - Compact one-off widget QA.
  - Safe strict-schema report.

## Sprint 9: Deterministic Model Admission Signoff

**Goal**: Make Phase 46 model admission produce a reliable safe five-gate report
in staging without weakening tenant route safety.

Sprint 8 deployed Phase 46 to staging, but the model-admission acceptance was
not fully green because newly added current models failed strict planner schema
checks, while the strongest seeded candidate passed four gates and then failed
the workflow gate under validator-specific native-tool loop conditions.

Sprint 9 closes that gap by clarifying validator gate ownership:

- `native_tool` proves the model can emit a native OpenRouter tool call.
- `real_workflow` proves the production planner/final-answer runtime path for
  the exact model with zero hidden fallback candidates.
- `real_workflow` keeps strict structured outputs enabled even when native-tool
  orchestration is disabled.
- Degraded weighted validation routes still constrain OpenRouter to the
  compatible endpoint slugs discovered by the metadata gate.

**Demo/Validation**:

- Local validator tests pass.
- Staging deploy runs the Sprint 9 image.
- A known-good route produces all five safe gate summaries.
- A known-bad route still fails safely before paid LLM gates when metadata is
  absent.
- Widget strict-schema report remains the proof for a tenant route order
  completing planner/tool/final phases together.

### Task 9.1: Clarify Validator Gate Ownership

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Keep `native_tool` as the native tool-call capability gate.
  Make `real_workflow` validate planner/final runtime completion by default,
  while still supporting full native-tool workflow validation through an
  explicit option.
- **Acceptance Criteria**:
  - Real workflow requires `planner` and `final_answer` phases by default.
  - Real workflow final-answer calls keep strict structured outputs enabled
    even when native-tool orchestration is disabled.
  - Degraded weighted validation routes still constrain OpenRouter to the
    compatible endpoint slugs discovered by the metadata gate.
  - Full tool workflow can still be requested explicitly.
  - Hidden model fallback count must remain zero.
- **Validation**:
  - Focused validator tests.

### Task 9.2: Harden Safe Workflow Failure Metadata

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_model_validator.ex`
  - `test/chatbot_hub_ve/operations/open_router_model_validator_test.exs`
- **Description**: Ensure wrapped workflow failures store safe failure messages,
  failure categories, and contract failures without stringifying session,
  message, provider body, prompt, or token-bearing structs.
- **Acceptance Criteria**:
  - Safe reports expose only failure code/category/contract and attempt count.
  - Reports do not include raw internal structs or secrets.
- **Validation**:
  - Focused validator test for wrapped workflow failures.

### Task 9.3: Align Staging Validation Attempt Budget

- **Location**:
  - `config/deploy.yml`
  - `docs/deployment/staging-runbook.md`
- **Description**: Raise the staging-only validation live-attempt cap enough for
  an explicit model-admission QA run, while catalog retry limits still bound
  automatic model retries.
- **Acceptance Criteria**:
  - Staging deploy env can run a complete validator pass after prior same-day
    widget QA attempts.
  - Docs explain the difference between live-attempt cap and catalog retry
    discard limit.
- **Validation**:
  - Staging deploy details and safe validation report.

### Task 9.4: Staging Revalidation QA

- **Location**:
  - Staging release evals
  - Widget/API smoke
- **Description**: Re-run known-good and known-bad admission checks against the
  deployed Sprint 9 image and preserve compact safe outputs.
- **Acceptance Criteria**:
  - Known-good report includes five passed gates.
  - Known-bad report fails safely before paid LLM gates when metadata is absent.
  - Widget report still has planner/tool/final phases and no hidden fallback.
- **Validation**:
  - `curl /up`
  - `kamal app details -d staging`
  - safe validator eval
  - safe strict-schema report

## Sprint 10: Widget Late-Success Retry Reconciliation

**Goal**: Prevent stale widget retry/error bubbles when a slow OpenRouter
workflow crosses the backend turn deadline but still produces a valid assistant
answer for the same customer turn.

Sprint 10 is a bounded Phase 46 follow-up from staging widget QA with DeepSeek
as the first tenant route. The observed session completed the intended
planner/tool/final workflow and stored a valid assistant answer, but the backend
deadline had already marked the durable turn failed. A later session snapshot
therefore contained both the assistant message and a failed retryable turn with
no linked `assistant_sequence`, which let the widget render both a retry bubble
and the successful answer.

This Sprint keeps the durable widget-turn contract intact:

- Real terminal failures still show the retry CTA.
- A late successful answer can reconcile only a same-retry
  `backend_turn_deadline` failure.
- Late results from an older retry generation must not overwrite an explicit
  customer retry.
- Widget recovery may refresh from the server after stream errors, but it must
  not expose secrets, raw prompts, provider bodies, or token-bearing data.

**Demo/Validation**:

- Focused turn lifecycle tests cover backend-deadline reconciliation and retry
  generation safety.
- Widget TypeScript typecheck passes.
- `mix precommit` passes.
- Staging deploy runs the Sprint 10 image.
- Staging QA proves the same slow-widget class resolves to one successful
  assistant answer with no stale retry bubble after completion.

### Task 10.1: Reconcile Same-Retry Backend Deadline Success

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Allow `mark_completed/4` to complete a turn that is already
  failed only when the failure category is `backend_turn_deadline` and the
  retry count still matches the running turn that produced the answer.
- **Acceptance Criteria**:
  - A backend-deadline failed turn can be linked to the late assistant message
    and transitioned to `completed`.
  - Failure metadata and public error state are cleared on reconciliation.
  - A late answer from an older retry generation does not complete a turn that
    has already been requeued or retried.
- **Validation**:
  - Focused chat turn lifecycle tests.

### Task 10.2: Suppress Stale Failed-Turn Hydration In The Widget

- **Location**:
  - `assets/js/widget_frame.ts`
- **Description**: Harden snapshot hydration so a failed turn does not insert a
  retry bubble when an assistant message already exists after that turn's user
  message. Add short bounded post-error snapshot refreshes so the widget can
  replace an initially failed stream state with the reconciled completed
  transcript.
- **Acceptance Criteria**:
  - Terminal failures without an assistant answer still show retry.
  - Completed late-success transcripts do not show both retry and success.
  - Existing public widget paths, event names, postMessage protocol, storage
    keys, and CSS hooks remain unchanged.
- **Validation**:
  - `npm --prefix assets run typecheck`
  - Compact staging widget QA.

### Task 10.3: Staging DeepSeek Late-Success QA

- **Location**:
  - Staging widget
  - safe session/strict-schema report evals
- **Description**: Deploy Sprint 10 and run a slow real widget turn with the
  tenant route order that surfaced the issue. Confirm a successful answer
  replaces any transient stream failure state and the session snapshot no longer
  hydrates stale retry UI beside the answer.
- **Acceptance Criteria**:
  - `/up` returns OK on the deployed image.
  - Safe session audit shows no failed turn with an unlinked assistant answer
    for the tested prompt.
  - Strict-schema report shows the expected OpenRouter route and no hidden model
    fallback.
- **Validation**:
  - `curl /up`
  - `kamal app details -d staging`
  - safe session and strict-schema report evals

## Testing Strategy

- Use Bypass for OpenRouter metadata client tests.
- Use fake providers for validation worker unit tests.
- Use existing strict-schema probe and request-builder tests to prove request
  shape without spending credits.
- Use Oban testing helpers for validation and cleanup jobs.
- Use LiveView tests for admin model catalog and tenant routing flows.
- Use `.qa/web` Playwright Chromium smoke for browser-facing admin changes.
- Run `mix precommit` at the end of every implementation sprint.
- Staging validation is required before marking Phase 46 complete because live
  OpenRouter provider behavior cannot be fully proven with local fakes.

## Security And Privacy Requirements

- Do not store raw prompts, raw customer messages, raw provider responses, API
  keys, widget tokens, hidden reasoning, or authorization headers in validation
  records, audit events, logs, telemetry, docs, or UI.
- Validation records may store safe identifiers, selected provider names, safe
  failure categories, response-shape flags, token counts, latency, throughput,
  and sanitized endpoint metadata.
- All global model catalog pages require admin authentication.
- Tenant route cleanup must remain tenant-scoped and audit logged.
- Validation jobs must not trust tenant params for authorization; they use
  system/admin catalog state and an explicit validation tenant/scope.

## Potential Risks And Gotchas

- OpenRouter endpoint metadata may be incomplete or temporarily stale. The
  tenant runtime weighted profile degrades to `none` when no safe ranked
  endpoints exist, while validation still constrains OpenRouter to compatible
  endpoint slugs discovered by metadata.
- `provider.order` and `provider.only` reduce OpenRouter's default routing
  flexibility. The plan keeps `allow_fallbacks: true`; validation constrains
  fallback to compatible endpoints, while tenant runtime ranking can degrade
  when endpoint scoring data is unusable.
- Dynamic catalog validation cannot rely on static DB check constraints over
  array values. Context-level validation and cleanup jobs become the source of
  truth for tenant route correctness.
- Removing `live_llm_model` is a compatibility break for any code or scripts
  that still read it. Sprint 6 must search and update all references.
- Real workflow validation consumes OpenRouter credits and depends on current
  provider availability. Failures must distinguish provider outages/timeouts from
  hard capability failures where possible.
- MiniMax-style failures can pass planner/tool probes but fail full native-tool
  workflow orchestration by exceeding native tool rounds. Sprint 9 keeps
  `native_tool` as the capability proof and makes default `real_workflow`
  validate the planner/final-answer runtime path; stricter native-tool workflow
  validation remains available as an explicit release probe.
- Browser QA should not be part of the automated model promotion gate; browser
  tests validate admin/widget surfaces, while backend validation gates promote
  models.

## Rollback Plan

- Sprint 1 is intentionally destructive in development. Rollback is a git revert
  before deployment, or a follow-up branch reintroducing Cerebras provider code
  if needed.
- Sprints 2-4 add new tables and workers before tenant runtime depends on them;
  they can be disabled by not exposing the admin UI or not enqueuing validation.
- Sprint 5 admin UI can be hidden from navigation if validation needs more work.
- Sprint 6 is the runtime switch. Rollback requires restoring static route
  validation and, if `live_llm_model` was dropped, using `live_llm_routes` to
  reconstruct the old mirror value only if legacy code is restored.
- Disabled model cleanup is idempotent and can be paused by disabling the cleanup
  worker queue before running tenant route updates.

## Execution Notes

- This is a high-risk, integration-heavy plan. Execute one sprint per batch under
  `docs/planner-execution-discipline.md`.
- Commit once per sprint.
- Do not skip Sprint 1. Removing Cerebras first keeps the dynamic model catalog
  OpenRouter-only from the start.
- Do not expose non-validated model ids in tenant LLM routing controls, even
  temporarily.
