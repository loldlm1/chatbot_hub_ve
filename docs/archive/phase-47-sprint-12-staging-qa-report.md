# Phase 47 Sprint 12 Staging QA Report

Date: 2026-06-02

## Scope

Sprint 12 deployed Phase 47 to staging and exercised the planned-tool-answer
runtime, widget surfaces, admin audit views, provider accounting, and safe log
handling.

Staging targets:

- Hub: `http://82.39.186.26:34160`
- Storefront: `http://82.39.186.26:34159`
- Deployed app image: `ghcr.io/loldlm1/chatbot_hub_ve:3f808045382a679894c5fa8c958281d0dc75046a`
- Source commit: `3f80804`
- Last Phase 47 code commit before the Sprint 12 plan/report commits: `c99a65a`
- Rollback path: `kamal rollback <version> -d staging`, or the staging raw-port
  recovery path `kamal app stop -d staging && kamal deploy -d staging`.

## Deployment

Result: PASS

- Pre-deploy `git status --short` was clean.
- Pre-deploy health returned `200` from `/up`.
- Deployed with the documented raw-port sequence:
  `kamal app stop -d staging && kamal deploy -d staging`.
- Release image built successfully, including `mix compile`, `mix assets.deploy`,
  and `mix release`.
- New container reported healthy on image `3f80804...`.
- Ran release migrations with
  `kamal app exec -d staging -p --reuse "bin/migrate"`.
- Applied migrations:
  - `20260601174426` canonicalized `widget_settings.workflow_contract` to
    `planned_tool_answer`.
  - `20260601220807` added provider usage accounting fields and constraints.

Post-deploy checks:

- `/up`: `200`
- `/admin/login`: `200`
- `/widget/v1/embed.js`: `200`
- `/widget/v1/frame?tenant_public_id=...&preview=true`: `200`
- Storefront `/`: `200`
- `widget_settings.workflow_contract`: `planned_tool_answer` for all checked
  rows.
- Oban queues had completed jobs for `catalog`, `chat`, `default`,
  `embeddings`, `llm_validation`, and `usage`.
- Sampled staging logs after deploy and after live QA had zero secret-like,
  authorization-like, raw-prompt-like, or boot error indicators.

## Browser QA

Result: PASS, with one QA harness improvement committed in this sprint.

- Admin economics:
  `BASE_URL=http://82.39.186.26:34160 npx playwright test tests/admin-economics.spec.mjs --project=chromium --reporter=line`
  - `1 passed`
- Staging widget storefront:
  `BASE_URL=http://82.39.186.26:34159/ HUB_URL=http://82.39.186.26:34160 npx playwright test tests/staging-widget.spec.mjs --reporter=line`
  - `10 passed`, `10 skipped`
- Widget tool activity:
  `HUB_URL=http://82.39.186.26:34160 npx playwright test tests/widget-tool-activity.spec.mjs --reporter=line`
  - `1 passed`, `3 skipped`
- Admin chat audit on the real Sprint 12 live session:
  `BASE_URL=http://82.39.186.26:34160 CHAT_AUDIT_TENANT_ID=2 CHAT_AUDIT_SESSION_ID=chat_sess_Z0AOxMeLtBlWbVCV6SPTwXBc CHAT_AUDIT_TURN_ID=chat_turn_HQqi5LVCmz3O0HQqO-IWTmCI npx playwright test tests/admin-chat-audit.spec.mjs --project=chromium --reporter=line`
  - `1 passed`
- Admin LLM attempt audit on the real post-tool planner attempt:
  `BASE_URL=http://82.39.186.26:34160 ATTEMPT_AUDIT_TENANT_ID=2 ATTEMPT_AUDIT_ATTEMPT_ID=1024 ATTEMPT_AUDIT_EXPECTED_TEXTS='openrouter/openai/gpt-oss-120b,OpenRouter response usage' ATTEMPT_AUDIT_EXPECTED_PROMPT_LAYER_TEXTS='<evidence_review_policy>' npx playwright test tests/admin-attempt-audit.spec.mjs --project=chromium --reporter=line`
  - `1 passed`

The attempt-audit smoke was made parameterizable so local fixture assertions
remain the default while staging can assert real provider/model and XML prompt
layer text.

## Live Workflow QA

Result: BLOCKED

Dry-run:

- Runner: `widget_turn`
- Evaluation kind: `single_session_tool_smoke`
- Workflow contract: `planned_tool_answer`
- Prompt budget: `8k`
- Planned live turns: `6`
- Max provider requests: `12`
- Daily attempt limit: `80`
- Remaining daily attempts after max: `68`

Live run:

- Session: `chat_sess_Z0AOxMeLtBlWbVCV6SPTwXBc`
- Result: `{:error, ...}`
- Failure type: `timeout`
- Duration: `98_512 ms`
- Provider requests before failure: `5`
- Aggregated usage in failed run: `8_580` input tokens, `1_377` output tokens.

Safe attempt summary:

- Attempt `1020`: `planner`, `initial_plan`, succeeded,
  `openrouter_response`, provider actual cost `170` micros.
- Attempt `1021`: `planner`, failed `invalid_response`,
  `missing_message_content`.
- Attempt `1022`: `planner`, `initial_plan`, succeeded, reconciled to
  `openrouter_generation`, provider actual cost `911` micros.
- Attempt `1023`: `tool_orchestrator`, succeeded with provider tool calls,
  `openrouter_response`, provider actual cost `93` micros.
- Attempt `1024`: `planner`, `evidence_review`, failed `invalid_response`,
  `invalid_shape`; had `search_catalog`, `5` server-side results, and
  `live_facts_status=succeeded`.
- Attempt `1025`: `planner`, failed `timeout`, `receive_timeout`; had
  `search_catalog`, `5` server-side results, and no provider usage.

Workflow behavior:

- First live turn completed.
- Second live turn reached the intended `planner -> tool -> evidence_review`
  shape, but the evidence-review planner failed strict output validation and
  then timed out on retry.
- The workflow did not loop endlessly, but it did not recover to
  `terminal_decision`, a refined query, a clarification, or a useful final
  answer.
- The Sprint 12 acceptance criterion "live staging turn proves recovery from
  insufficient or mismatched evidence without looping" is not satisfied yet.

## Provider Accounting

Result: PASS, with live workflow blocker noted separately.

- Successful OpenRouter response attempts recorded `usage_source` from provider
  response usage.
- Attempt `1022` generation reconciliation succeeded once and then skipped on a
  second call, proving idempotence for the sampled generation id.
- Attempt `1025` skipped reconciliation because the timeout attempt had no
  usable generation/usage data.
- Usage events for attempts `1021` through `1025` separated:
  - `openrouter_generation` for reconciled attempt `1022`.
  - `openrouter_response` for attempts `1023` and `1024`.
  - `missing_provider_usage` for timeout attempt `1025`.
  - local-estimate fallback for attempt `1021`.
- Daily rollup for tenant `2` and date `2026-06-02` refreshed successfully:
  - Succeeded OpenRouter attempt rollup: `3` events, provider actual cost
    `1_174` micros.
  - Failed OpenRouter attempt rollup: `3` events, provider actual cost
    `162` micros.

## Blocker

Severity: HIGH

The real planned-tool-answer workflow fails in the post-tool planner path on
staging. Reproduction is the bounded Sprint 12 live tool-smoke run against the
staging validation tenant. The failure is not catalog retrieval itself: server
evidence included `search_catalog`, `5` results, and successful live facts.
The failure is planner/provider handling after evidence review:

- `evidence_review` strict output failed with `invalid_shape`.
- The follow-up planner retry timed out with `receive_timeout`.
- The turn ended failed instead of escalating deterministically to
  `terminal_decision`, revised-query gating, clarification, or final answer.

Recommended Sprint 13 focus:

- Audit `evidence_review` structured-output parsing and retry handling.
- Add a deterministic fallback when evidence review receives valid server
  evidence but strict output fails or the retry times out.
- Confirm the fallback preserves the max-three-planner-call contract and does
  not open another materially-identical tool round.
- Add a regression case around `search_catalog` evidence with `5` results where
  evidence-review output is malformed or times out.

## Go/No-Go

No-go for production rollout and no-go for closing Phase 47.

Go for Sprint 13 quality audit/fixes. Deployment, admin/widget browser smoke,
provider accounting, log-safety sampling, XML prompt audit rendering, and usage
rollups are healthy enough to continue, but the real planned-tool-answer
workflow blocker must be fixed and redeployed before Phase 47 is considered
complete.
