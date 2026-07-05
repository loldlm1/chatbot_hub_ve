# Staging Deployment Runbook

This runbook deploys `agentic_assistant_platform_ve` to the current staging VPS
with Kamal and validates the staging e-commerce to platform integration path.

The first staging deployment intentionally uses raw HTTP `IP:PORT`:

- Rails/Spree admin, Store API, media, checkout/payment, and contract origin:
  `http://82.39.186.26:34159`
- Public customer storefront and active widget QA target:
  `http://82.39.186.26:34161/ve/es`
- Agentic Assistant Platform VE staging target: `http://82.39.186.26:34160`
- Deploy user: `admin@82.39.186.26`
- Image: `ghcr.io/loldlm1/agentic_assistant_platform_ve`

Use the staging wrapper for routine Kamal operations:

```bash
KAMAL_ENV_FILE=.env.staging bin/kamal-staging deploy
```

After a deploy passes the Phoenix `/up` check, the wrapper runs
`kamal prune all` for the Phoenix staging service. This keeps the configured
three local rollback releases while removing older Phoenix staging containers
and images. Set `KAMAL_STAGING_PRUNE_AFTER_DEPLOY=false` only for a temporary
release window that needs extra local rollback containers.

BuildKit, apt, journald, and snap cache cleanup is intentionally handled by the
Rails-owned shared VPS cleanup helper, not by the Phoenix deploy wrapper. Do
not run broad Docker prune commands from this repo, and never remove Docker
volumes or database paths for disk cleanup.

This is a staging-only setup. A future domain/TLS deployment should re-enable
Phoenix force SSL at build time and use Kamal proxy routing instead of direct
port publishing.

Current status:

- Staging platform is deployed and healthy at `http://82.39.186.26:34160`.
- `/up` returns `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
- `/admin` redirects to `/admin/login`.
- Database migrations are up.
- Sprint 16 reset/bootstrap completed on June 8, 2026 at release
  `9dfe1c644c0c1b44266b12d5c6f641393f50efc3`: one owner login exists, owner
  authentication succeeds, and tenants/widget/e-commerce/chat data are empty.
- Rails storefront widget and contract smokes pass after the Phase 55 relink.
  Recreate the tenant, origin, widget token, e-commerce connection, and
  integration event key after any future platform-only staging reset.
- Platform Phase 17 browser QA still needs to be rerun after each platform deploy that
  changes widget assets and after tenant/widget setup exists.
- Phase 47 completed on June 2, 2026 at staging commit
  `7087fed475267fd55d111449804dd82c30c65f35`; the final route-order tool smoke
  passed with visible route diagnostics and a clean sampled log scan.
- Phase 50 completed on June 7, 2026. The final audited Rails widget workflow
  passed with catalog cards and without ever rendering a retry CTA. Active
  audited application release:
  `29a4623664042bdd72243f51d98f1a41f1bc4f74`. Sprint 12 rollback release:
  `31566e3126a1791852f36216ee6e8e4c51e6e501`.
  See the merged Sprint 12 and Sprint 13 reports in
  `docs/archive/phase-50-llm-prompt-runtime-architecture-plan.md`.
- Phase 51 completed on June 7, 2026. The audited release is the Sprint 15
  closure commit recorded by the deployment handoff. The immediate rollback
  image is
  `9f6144dd3ed8c0e583ef9352c3b7d81341464d1e_uncommitted_617df6b2b445b5ae`.
  One bounded Rails widget workflow produced catalog cards with no retry CTA,
  then reconciled through the global overview, tenant analytics, conversation,
  turn, attempt, prompt evidence, and sanitized export surfaces with zero
  browser, request, or failed-response errors.
- Phase 52 completed staging Sprint 8 validation on June 9, 2026. The fresh
  widget session is `chat_sess_tMyBeRQ0tlm3WZ_UGDjy15Dc`, with turn
  `chat_turn_yZmk0pBoG-xL-LTGOxKOUOpp` and attempts `4..9`. The active Rails
  storefront tenant is `ten_b_4zorHBybq1pf-v`; pass this explicitly in widget
  QA commands because older local env files may still point at a previous
  validation tenant.
- Phase 55 technical namespace rebrand completed on June 15, 2026. Phoenix
  staging is running image
  `ghcr.io/loldlm1/agentic_assistant_platform_ve:104d2a19666978986c9198e66616a8fc2e2b48a3`.
  Rails staging is running image
  `ghcr.io/loldlm1/spree_store_ve:ce8c1417afdb0c7590531b822053f78e9378fc14`.
  The Phoenix staging database was reset and relinked to the Rails staging
  store; the Rails staging database was not reset.
- Phase 56 Phoenix RAG/Search Consolidation completed on June 19, 2026.
  Phoenix staging is now running image
  `ghcr.io/loldlm1/agentic_assistant_platform_ve:967573eff279dfa9b3bd97a3ebabd6009172cde1`.
  The active tenant `ten_b_4zorHBybq1pf-v` has semantic Bumblebee RAG ready
  with 126 active products, 126 products with chunks, and zero missing,
  local-hash, pending, or failed active chunks.
- Phase 67 current workflow migration completed local implementation on
  July 3, 2026. The live chat default remains the static
  `planned_tool_answer` runtime. Assignment-backed live execution is available
  only for explicitly enabled tenant storefront staging scopes through
  `:agentic_workflow_runtime_adoption`.

## Phase 68 Canary Rollout Vocabulary

Phase 68 treats staging as the production-readiness validation target because
there is not yet a production app. The static `planned_tool_answer` runtime
remains the broad default while assignment-backed execution is validated only
through trusted server-side canary controls.

Use these terms consistently in Phase 68 command output, audit notes, operator
handoffs, and admin UI:

- `static_default`: unselected traffic runs through
  `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow`.
- `assignment_canary`: explicitly selected traffic runs through
  `AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow`.
- `assignment_observed`: canary traffic has enough safe evidence for operator
  review.
- `assignment_ready`: an operator-approved readiness state after deterministic
  eval, live-provider eval, observation, and rollback review.
- `assignment_blocked`: canary traffic is halted by gate, kill switch, unsafe
  metadata, failed evidence, unsupported shape, or rollback trigger.

An active persisted workflow assignment is not the same as broad live runtime
adoption. Runtime adoption must be selected by trusted server-side policy and
must never depend on browser params, widget attributes, browser storage,
postMessage payloads, model output, or user-supplied workflow IDs.

## Phase 67 Staging Runtime Migration Runbook

Phase 67 migrates only one explicitly allowlisted tenant storefront staging
scope to the persisted `planned_tool_answer` assignment-backed runtime. Keep
production and unmigrated tenants on the static runtime.

Use a safe tenant public ID. Do not paste raw widget tokens, integration
tokens, provider keys, customer messages, prompts, provider payloads, or tool
payloads into docs, shell history, screenshots, logs, or audit notes.

Set the target tenant in the local shell used for commands:

```bash
TENANT_PUBLIC_ID=ten_...
```

Bootstrap or verify the app-managed workflow template, immutable workflow
version, deterministic eval run, and gate decision:

```bash
mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_live
```

Activate the tenant storefront staging assignment only after the summary shows
a valid workflow version, completed eval run, and passed gate decision:

```bash
mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_live \
  --activate
```

Verify an already bootstrapped scope without creating missing rows:

```bash
mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_live \
  --verify-only
```

On the staging VPS, run the same task through the release:

```bash
kamal app exec -d staging --reuse \
  "env -u PHX_SERVER TENANT_PUBLIC_ID=$TENANT_PUBLIC_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase67_workflow_bootstrap(tenant_public_id: System.fetch_env!(\"TENANT_PUBLIC_ID\"), environment: \"staging\", rollout_scope: \"assignment_live\", verify_only: true) |> AgenticAssistantPlatformVe.Seeds.print_phase67_workflow_bootstrap_summary()'"
```

The printed summary must contain only public IDs, hashes, statuses, and reason
codes. Required fields:

- `workflow.public_id`
- `workflow_version.public_id`
- `eval_run.public_id`
- `gate_decision.public_id`
- `gate_decision.decision: passed`
- `assignment.public_id` after activation
- `environment: staging`
- `rollout_scope: assignment_live`
- `graph_hash` and `compiled_hash`

Enable runtime adoption for one staging tenant. The current implementation
reads application config from `:agentic_workflow_runtime_adoption`; a remote
console value is useful for a bounded validation session and is cleared by a
restart unless the same config is made persistent in release configuration.

```elixir
Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: true,
  environment: "staging",
  rollout_scope: "assignment_live",
  tenant_public_ids: [System.fetch_env!("TENANT_PUBLIC_ID")]
)
```

Disable runtime adoption immediately by deleting or disabling the same config:

```elixir
Application.delete_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption)

Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: false
)
```

Verify runtime eligibility from a remote shell without exposing private data:

```elixir
alias AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.LiveAssignmentResolver
alias AgenticAssistantPlatformVe.Assistants.RuntimeScope
alias AgenticAssistantPlatformVe.Tenants

{:ok, scope} = Tenants.fetch_scope_by_public_id(System.fetch_env!("TENANT_PUBLIC_ID"))
{:ok, runtime_scope} = RuntimeScope.from_tenant_scope(scope)
LiveAssignmentResolver.resolve(runtime_scope, workflow_contract: "planned_tool_answer")
```

Expected selected result:

```elixir
{:assignment, _loaded, %{
  "workflow_runtime_source" => "assignment",
  "adoption_decision" => "selected",
  "environment" => "staging",
  "rollout_scope" => "assignment_live"
}}
```

Expected blocked results include safe `blocked_reason` values such as
`missing_assignment`, `failed_gate`, `killed`, `unsupported_workflow`, or
`invalid_version`.

After one bounded widget/chat smoke, check only safe audit metadata:

```elixir
AgenticAssistantPlatformVe.Audit.list_events(
  action: "runtime.agentic_workflow.adoption"
)
|> Enum.map(&Map.take(&1.metadata, [
  "workflow_runtime_source",
  "adoption_decision",
  "blocked_reason",
  "workflow_public_id",
  "workflow_version_public_id",
  "assignment_public_id",
  "gate_decision_public_id",
  "eval_run_public_id",
  "environment",
  "rollout_scope"
]))
```

Do not inspect or paste raw transcripts, prompt bodies, provider request or
response bodies, tool arguments, tool results, credentials, tokens, or token
digests.

Persisted assignment rollback uses the existing eval-gated assignment API. Use
the admin builder rollback flow when available. From a controlled console, pass
the prior known-good workflow version loaded by trusted server-side lookup:

```elixir
AgenticAssistantPlatformVe.AgenticWorkflows.rollback_to_version(
  runtime_scope,
  prior_known_good_workflow_version,
  "storefront",
  environment: "staging",
  rollout_scope: "assignment_live",
  metadata: %{"source" => "phase67_staging_runbook"}
)
```

The rollback target must have compatible passing eval evidence. Prefer
disabling `:agentic_workflow_runtime_adoption` first for immediate mitigation,
then roll the persisted assignment back if assignment-backed staging traffic
will be re-enabled.

## Phase 68 Staging Canary Rollout Drill

Phase 68 validates assignment-backed `planned_tool_answer` execution as
production-ready in staging only. It does not flip the broad default runtime:
unselected traffic stays on the static `planned_tool_answer` runtime.

Use one trusted tenant storefront scope. Do not paste raw widget tokens,
integration tokens, admin tokens, provider keys, customer messages, prompt
bodies, provider request or response bodies, tool arguments, tool results,
token digests, authorization headers, screenshots with private data, hidden
reasoning, or unrestricted logs into docs, shell history, screenshots, traces,
or audit notes.

Set the target tenant and observation threshold in the operator shell:

```bash
TENANT_PUBLIC_ID=ten_...
PHASE68_MIN_CANARY_TURNS=10
```

Start by verifying the Phase 67 workflow bootstrap for the Phase 68 canary
rollout scope:

```bash
mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary \
  --verify-only
```

If verify-only reports a missing workflow, version, deterministic eval, gate,
or assignment, bootstrap and activate the same canary scope:

```bash
mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary

mix agentic_assistant_platform_ve.phase67.workflow_bootstrap \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary \
  --activate
```

The deterministic gate must show `gate_decision.decision: passed`,
`environment: staging`, `rollout_scope: assignment_canary`, and matching
`graph_hash`, `sidecar_hash`, and `compiled_hash`.

Run the mandatory live-provider readiness eval only when staging provider
credentials and the target tenant setup are intentionally available. This step
must perform real live LLM attempts before any operator marks the canary ready:

```bash
mix agentic_assistant_platform_ve.phase68.live_eval \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary \
  --run
```

Use the same task without `--run` to verify existing live-provider evidence
without spending another provider call:

```bash
mix agentic_assistant_platform_ve.phase68.live_eval \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary
```

On the staging VPS, run the live eval through the release only during an
operator-approved validation window:

```bash
kamal app exec -d staging --reuse \
  "env -u PHX_SERVER TENANT_PUBLIC_ID=$TENANT_PUBLIC_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase68_live_eval(tenant_public_id: System.fetch_env!(\"TENANT_PUBLIC_ID\"), environment: \"staging\", rollout_scope: \"assignment_canary\", run: true) |> AgenticAssistantPlatformVe.Seeds.print_phase68_live_eval_summary()'"
```

Enable assignment-backed canary selection for exactly the trusted staging
tenant. This remote-console config is useful for a bounded validation session
and is cleared by restart unless persisted separately in release config:

```elixir
Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: true,
  strategy: "allowlist",
  environment: "staging",
  rollout_scope: "assignment_canary",
  tenant_public_ids: [System.fetch_env!("TENANT_PUBLIC_ID")],
  min_live_eval_required: true
)
```

Observe the canary with the safe summary command. The observation window is an
operator-approved shorter staging window plus the configured minimum sample
threshold, not a fixed 24-hour requirement:

```bash
mix agentic_assistant_platform_ve.phase68.canary_observe \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_canary \
  --min-canary-turns "$PHASE68_MIN_CANARY_TURNS" \
  --max-observation-records 500 \
  --audit
```

On the staging VPS:

```bash
kamal app exec -d staging --reuse \
  "env -u PHX_SERVER TENANT_PUBLIC_ID=$TENANT_PUBLIC_ID PHASE68_MIN_CANARY_TURNS=$PHASE68_MIN_CANARY_TURNS bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase68_canary_observe(tenant_public_id: System.fetch_env!(\"TENANT_PUBLIC_ID\"), environment: \"staging\", rollout_scope: \"assignment_canary\", min_canary_turns: String.to_integer(System.get_env(\"PHASE68_MIN_CANARY_TURNS\", \"10\")), max_observation_records: 500, audit: true) |> AgenticAssistantPlatformVe.Seeds.print_phase68_canary_observe_summary()'"
```

Initial development staging thresholds:

- deterministic eval gate: `passed`
- live-provider readiness eval: `passed`
- canary observation: at least `PHASE68_MIN_CANARY_TURNS` safe assignment-backed
  turns, default `10`
- rollback recommendation: `ready`
- activation kill switch: clear
- unsafe metadata findings: `0`
- unsupported workflow shape findings: `0`
- provider request cap breaches: `0`
- critical public widget/API contract regressions: `0`

Run a public contract smoke after canary traffic is observed. Use the public
widget shell smoke against the current Next.js storefront:

```bash
BASE_URL=http://82.39.186.26:34161/ve/es \
PLATFORM_URL=http://82.39.186.26:34160 \
TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" \
npm --prefix .qa/web exec playwright test \
  tests/staging-widget.spec.mjs \
  --project=chromium \
  --reporter=dot
```

At minimum, verify platform health and the public widget script without
printing private config:

```bash
curl -fsS http://82.39.186.26:34160/up
curl -fsS http://82.39.186.26:34160/widget/v1/embed.js >/tmp/aapv-widget-embed.js
```

Review only safe audit metadata:

```elixir
AgenticAssistantPlatformVe.Audit.list_events(
  action: "runtime.agentic_workflow.canary_observation"
)
|> Enum.map(&Map.take(&1.metadata, [
  "runtime_default",
  "runtime_source",
  "workflow_public_id",
  "workflow_version_public_id",
  "assignment_public_id",
  "environment",
  "rollout_scope",
  "graph_hash",
  "sidecar_hash",
  "compiled_hash",
  "deterministic_gate",
  "live_provider_eval",
  "observation",
  "counts",
  "rollback_review"
]))
```

Disable canary traffic immediately by deleting or disabling
`:agentic_workflow_runtime_adoption`:

```elixir
Application.delete_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption)

Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: false
)
```

If assignment-backed staging traffic will be re-enabled, roll the persisted
assignment back only to a prior known-good version loaded by trusted
server-side lookup and backed by compatible passing eval evidence:

```elixir
AgenticAssistantPlatformVe.AgenticWorkflows.rollback_to_version(
  runtime_scope,
  prior_known_good_workflow_version,
  "storefront",
  environment: "staging",
  rollout_scope: "assignment_canary",
  metadata: %{"source" => "phase68_staging_canary_runbook"}
)
```

### Phase 68 Staging Readiness Checklist

Complete this checklist before marking assignment-backed execution
production-ready for the current tenant storefront workflow:

- [ ] Phase 67 bootstrap verify-only passed for `staging.assignment_canary`.
- [ ] Deterministic required eval gate passed for the selected workflow version.
- [ ] Mandatory live-provider readiness eval passed using real staging LLM
  attempts.
- [ ] Canary runtime config selected only the intended trusted tenant or
  assistant allowlist.
- [ ] Observation threshold met for the configured minimum canary turn sample.
- [ ] Rollback trigger recommendation is `ready`.
- [ ] Activation kill switch is clear.
- [ ] Public widget smoke or API smoke passed with no critical public contract
  regression.
- [ ] Safe audit review found no unsafe metadata, raw prompts, raw messages,
  provider payloads, tool payloads, credentials, tokens, token digests,
  authorization headers, private screenshots, or hidden reasoning.
- [ ] Immediate rollback by disabling `:agentic_workflow_runtime_adoption` was
  tested or rehearsed.
- [ ] Persisted assignment rollback target is known-good and has compatible
  passing eval evidence, or assignment rollback is explicitly not needed.
- [ ] Broad default migration remains deferred to a later phase.

## Phase 69 Staging Default Runtime Migration

Phase 69 flips the approved staging tenant storefront
`planned_tool_answer` path from the static runtime to the
assignment-backed default runtime. It uses the separate
`assignment_default` rollout scope. Production enablement is not part of this
runbook.

Use one trusted tenant storefront scope. Do not paste raw widget tokens,
integration tokens, admin tokens, provider keys, customer messages, prompt
bodies, provider request or response bodies, tool arguments, tool results,
token digests, authorization headers, screenshots with private data, hidden
reasoning, or unrestricted logs into docs, shell history, screenshots, traces,
or audit notes.

Set the target tenant and default observation threshold:

```bash
TENANT_PUBLIC_ID=ten_...
PHASE69_MIN_DEFAULT_TURNS=10
```

Verify or create the `assignment_default` workflow, deterministic eval, gate,
and active assignment. Verify-only must pass before the flip; activate only when
the selected workflow version and gate decision are expected:

```bash
mix agentic_assistant_platform_ve.phase69.default_workflow \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --verify-only

mix agentic_assistant_platform_ve.phase69.default_workflow \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --activate
```

On the staging VPS, run the same verification through the release:

```bash
kamal app exec -d staging --reuse \
  "env -u PHX_SERVER TENANT_PUBLIC_ID=$TENANT_PUBLIC_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase67_workflow_bootstrap(tenant_public_id: System.fetch_env!(\"TENANT_PUBLIC_ID\"), environment: \"staging\", rollout_scope: \"assignment_default\", verify_only: true) |> AgenticAssistantPlatformVe.Seeds.print_phase67_workflow_bootstrap_summary()'"
```

The printed summary must contain only public IDs, statuses, hashes, counts, and
reason codes. Do not print raw structs with private metadata.

Run the live-provider readiness eval for the same default scope. This performs
real live LLM attempts and must be done only during an operator-approved
staging validation window:

```bash
mix agentic_assistant_platform_ve.phase68.live_eval \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --environment staging \
  --rollout-scope assignment_default \
  --run
```

Verify and seal readiness after deterministic gate and live-provider readiness
evidence pass:

```bash
mix agentic_assistant_platform_ve.phase69.default_ready \
  --tenant-public-id "$TENANT_PUBLIC_ID"

mix agentic_assistant_platform_ve.phase69.default_ready \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --seal
```

Run a pre-flip public widget smoke before enabling default adoption. The
non-provider shell smoke must pass against the current Next.js storefront:

```bash
BASE_URL=http://82.39.186.26:34161/ve/es \
PLATFORM_URL=http://82.39.186.26:34160 \
TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" \
npm --prefix .qa/web exec playwright test \
  tests/staging-widget.spec.mjs \
  --project=chromium \
  --reporter=dot
```

Run exactly one bounded real widget LLM attempt before the flip when provider
credentials and admin QA env are intentionally available:

```bash
PHASE51_STAGING_CORRELATION=true \
WIDGET_TENANT_PUBLIC_ID="$TENANT_PUBLIC_ID" \
WIDGET_ORIGIN=http://82.39.186.26:34161/ve/es \
PLATFORM_URL=http://82.39.186.26:34160 \
npm --prefix .qa/web run test:phase-70-live-widget
```

Latest Phase 70 pre-flip evidence, 2026-07-03:

- Staging release runtime adoption config was unset or disabled:
  `enabled=nil`, `mode=nil`, `rollout_scope=nil`, and allowlist counts `0`.
- `npx playwright test tests/staging-widget.spec.mjs --project=chromium
  --reporter=dot`: passed with 4 tests and 1 intentional skip against
  `http://82.39.186.26:34161/ve/es`.
- `PHASE51_STAGING_CORRELATION=true ... npm run test:phase-70-live-widget`:
  passed with public evidence IDs
  `chat_sess_gAdRh9VwOeeBGqoH0cLXkVEP`,
  `chat_turn_zMa3kUAO4bl4tRe_Dk26hWQq`, and attempt `107`.
- Safe request statuses were config `200`, session create `201`, and turn
  stream `200`. Browser/admin error, request failure, and failed-response
  counts were all `0`.
- No raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs,
  screenshots, traces, videos, or hidden reasoning were recorded.

Enable assignment-backed default runtime adoption for the trusted staging
tenant. Persist these values through the staging release environment only after
the pre-flip evidence above is accepted:

```bash
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ENABLED=true
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_MODE=default
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_STRATEGY=allowlist
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ENVIRONMENT=staging
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_ROLLOUT_SCOPE=assignment_default
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_TENANT_PUBLIC_IDS="$TENANT_PUBLIC_ID"
AGENTIC_WORKFLOW_RUNTIME_ADOPTION_MIN_LIVE_EVAL_REQUIRED=true
```

For a bounded remote-console validation session that is cleared by restart,
operators may set the runtime config directly:

```elixir
Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: true,
  mode: "default",
  strategy: "allowlist",
  environment: "staging",
  rollout_scope: "assignment_default",
  tenant_public_ids: [System.fetch_env!("TENANT_PUBLIC_ID")],
  min_live_eval_required: true
)
```

Latest Phase 70 assignment-default flip evidence, 2026-07-03:

- Staging release `31b9afe175b58bf530c9cea86cb59c0014166e67` booted healthy
  with assignment-backed default adoption enabled through server-side env.
- Default workflow provisioning for `staging.assignment_default` selected
  workflow `wf_q1cIk8PpMrYZfVHU`, version `wfv_debxxow_RXllpuJc`,
  assignment `wfa_9DhUcJ064jbZJ56i`, deterministic gate
  `wfg_bh1YsCaKeq25ibnq`, graph hash
  `4f81213c6f586e8fa5479ebcde932893472c9dcb0244150b694bdf869daf6363`,
  sidecar hash `c66d84b20522bd74a91b43f54ff4e85fc0ee5cccb9efd78b12cb146b2ecbf5e0`,
  and compiled hash
  `96007b33ae2545309e2afa52b480f95a05089fe752345458b4b51193fe36df7b`.
- Live-provider readiness eval `wfe_i94ZndKiJHqXGrwK` passed for
  `assignment_default` with 5 required cases passed, 0 failed, 0 blocked, and
  0 skipped.
- Default readiness was sealed at `2026-07-03T19:01:24Z` for the selected
  assignment and workflow hashes.
- Safe release-side resolver validation reported `enabled=true`,
  `mode=default`, `strategy=allowlist`, `environment=staging`,
  `rollout_scope=assignment_default`, tenant allowlist count `1`, assistant
  allowlist count `0`, `min_live_eval_required=true`, and selected
  `workflow_runtime_source=assignment`.
- Sprint 5 observation, safe audit review, and rollback rehearsal were
  accepted on release `7845f1b6dfdb11465ed9f39253dd8ce9a5445a37`. The latest
  default observation recorded 11 default turns against a threshold of 10,
  `rollback.recommendation=ready`, and no rollback trigger codes.
- The latest safe audit projection reported safe metadata/projections for
  default observation, default readiness, and runtime adoption records. The
  latest observation counts were `workflow_step_count=28`,
  `llm_attempt_count=39`, `failed_llm_attempt_count=18`,
  `provider_error_count=1`, `schema_failure_count=0`,
  `unsafe_runtime_metadata_count=0`, and
  `unsupported_workflow_shape_count=0`.
- Rollback rehearsal restored the accepted final state. Config disable resolved
  to `workflow_runtime_source=static` with `blocked_reason=adoption_disabled`;
  transaction-rolled-back assignment disable resolved with
  `blocked_reason=missing_assignment`; transaction-rolled-back kill switch
  resolved with `blocked_reason=killed`; active assignment
  `wfa_9DhUcJ064jbZJ56i` remained active afterward.
- No raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs,
  screenshots, traces, videos, or hidden reasoning were recorded.

Latest Phase 70 post-flip widget evidence, 2026-07-03:

- `npx playwright test tests/staging-widget.spec.mjs --project=chromium
  --reporter=dot`: passed with 2 applicable tests and 3 intentional
  prerequisite skips against `http://82.39.186.26:34161/ve/es`.
- `PHASE51_STAGING_CORRELATION=true ... npm run test:phase-70-live-widget`:
  passed with public evidence IDs
  `chat_sess_HPjpzDitROcwv6mt-Lqajjxx`,
  `chat_turn_Oz3DCSdluTsL5Kym1Rj8YSWT`, and attempt `146`.
- Safe request statuses were config `200`, session create `201`, and turn
  stream `200`. Browser/admin error, request failure, and failed-response
  counts were all `0`.
- Safe metadata verification for attempt `146` and the linked workflow steps
  showed `workflow_runtime_source=assignment`,
  `rollout_scope=assignment_default`, `default_selection=selected`,
  assignment `wfa_9DhUcJ064jbZJ56i`, workflow `wf_q1cIk8PpMrYZfVHU`, version
  `wfv_debxxow_RXllpuJc`, gate `wfg_bh1YsCaKeq25ibnq`, and live eval
  `wfe_i94ZndKiJHqXGrwK`.
- No raw prompts, raw customer messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private logs,
  screenshots, traces, videos, or hidden reasoning were recorded.

Run the post-flip public widget smoke and exactly one bounded real widget LLM
attempt again against the same Next.js storefront. The public contract must
remain stable, and the post-flip attempt, audit, and workflow-step metadata
must include:

- `workflow_runtime_source: "assignment"`
- `rollout_scope: "assignment_default"`
- `default_selection: "selected"`

Observe post-flip default traffic with the safe default observation command:

```bash
mix agentic_assistant_platform_ve.phase69.default_observe \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --min-default-turns "$PHASE69_MIN_DEFAULT_TURNS" \
  --max-observation-records 500 \
  --audit
```

On the staging VPS:

```bash
kamal app exec -d staging --reuse \
  "env -u PHX_SERVER TENANT_PUBLIC_ID=$TENANT_PUBLIC_ID PHASE69_MIN_DEFAULT_TURNS=$PHASE69_MIN_DEFAULT_TURNS bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase69_default_observe(tenant_public_id: System.fetch_env!(\"TENANT_PUBLIC_ID\"), environment: \"staging\", rollout_scope: \"assignment_default\", min_default_turns: String.to_integer(System.get_env(\"PHASE69_MIN_DEFAULT_TURNS\", \"10\")), max_observation_records: 500, audit: true) |> AgenticAssistantPlatformVe.Seeds.print_phase69_default_observe_summary()'"
```

Review only safe audit metadata:

```elixir
AgenticAssistantPlatformVe.Audit.list_events(
  action: "runtime.agentic_workflow.default_observation"
)
|> Enum.map(&Map.take(&1.metadata, [
  "runtime_default",
  "runtime_source",
  "workflow_public_id",
  "workflow_version_public_id",
  "assignment_public_id",
  "environment",
  "rollout_scope",
  "graph_hash",
  "sidecar_hash",
  "compiled_hash",
  "deterministic_gate",
  "live_provider_eval",
  "observation",
  "counts",
  "rollback_review"
]))
```

Disable default adoption immediately by deleting or disabling the same runtime
config:

```elixir
Application.delete_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption)

Application.put_env(:agentic_assistant_platform_ve, :agentic_workflow_runtime_adoption,
  enabled: false
)
```

Disable the persisted default assignment when assignment-backed default traffic
should stop resolving after config is re-enabled:

```bash
mix agentic_assistant_platform_ve.phase69.default_workflow \
  --tenant-public-id "$TENANT_PUBLIC_ID" \
  --disable
```

Assignment rollback must use a prior known-good workflow version loaded by
trusted server-side lookup and backed by compatible passing deterministic,
live-provider, and readiness evidence:

```elixir
AgenticAssistantPlatformVe.AgenticWorkflows.rollback_to_version(
  runtime_scope,
  prior_known_good_workflow_version,
  "storefront",
  environment: "staging",
  rollout_scope: "assignment_default",
  metadata: %{"source" => "phase69_staging_default_runbook"}
)
```

### Phase 69 Default Acceptance Checklist

- [x] `assignment_default` workflow verify-only passed for the trusted tenant.
- [x] Deterministic required eval gate passed for the selected workflow version.
- [x] Live-provider readiness eval passed using real staging LLM attempts.
- [x] Default readiness seal was recorded for the selected assignment, workflow
  version, and hashes.
- [x] Pre-flip public widget smoke passed.
- [x] Pre-flip bounded real widget LLM attempt passed.
- [x] Runtime config selected only `staging.assignment_default` for the trusted
  tenant allowlist.
- [x] Post-flip public widget smoke passed.
- [x] Post-flip bounded real widget LLM attempt passed and showed
  assignment-backed default metadata.
- [x] Default observation threshold met for `PHASE69_MIN_DEFAULT_TURNS`.
- [x] Rollback trigger recommendation is `ready`.
- [x] Safe audit review found no unsafe metadata, raw prompts, raw messages,
  provider payloads, tool payloads, credentials, tokens, token digests,
  authorization headers, private screenshots, or hidden reasoning.
- [x] Immediate config disable was rehearsed.
- [x] Assignment disable or rollback target is known and safe.

### Phase 69 Static Retirement Stop Gate

Do not delete, rename away, or bypass the static
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow` runtime until every
Phase 69 default acceptance item above has passed on staging and the evidence
has been operator-reviewed.

Phase 70 Sprint 6 completed that retirement in active code/tests. The shared
planner/tool/final-answer coordinator is now
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine`, and
assignment-backed execution calls it through
`AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow`.
When assignment-backed adoption is disabled, unselected, missing, killed, or
invalid after this point, `Chat` returns bounded unavailable behavior instead
of falling back to the retired static wrapper.

Static retirement is blocked when any of the following is missing or failed:

- default readiness seal for the selected assignment and workflow hashes
- pre-flip public widget/API smoke
- pre-flip bounded real widget LLM attempt
- post-flip public widget/API smoke
- post-flip bounded real widget LLM attempt with
  `workflow_runtime_source: "assignment"` and
  `rollout_scope: "assignment_default"`
- default observation threshold and rollback recommendation `ready`
- safe audit review
- rollback rehearsal through config disable, assignment disable, kill switch,
  or assignment rollback

After static retirement, disabling runtime config no longer falls back to the
static runtime. The safe behavior is assignment disable/revocation, assignment
rollback to a compatible known-good version, activation kill switch, or bounded
public failure until a fixed default assignment is available.

### Phase 70 Closeout

Phase 70 closed on July 3, 2026 after the static runtime was retired from
active code/tests and the staging stack was redeployed to
`292b282b8532874751145f26c6bd261bcb3eac8d`.

Closeout evidence:

- `kamal app boot -d staging --version 292b282b8532874751145f26c6bd261bcb3eac8d`
  booted a healthy Phoenix staging container on direct port `34160`.
- `/up` returned `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
- `kamal app version -d staging` reported
  `292b282b8532874751145f26c6bd261bcb3eac8d`.
- Focused runtime validation passed with 62 tests and 0 failures.
- Static-retirement regression coverage passed with 136 tests and 0 failures.
- Deterministic Next.js storefront widget smoke passed from `.qa/web` with 4
  tests passed and 1 expected prerequisite skip.
- Live-only browser specs stayed opt-in guarded during closeout; accepted live
  widget evidence remains the bounded Phase 70 Sprint 2 and Sprint 4 evidence.
- Final local quality gates passed: `mix format --check-formatted`,
  `mix compile --warnings-as-errors`, `git diff --check`, and
  `mix precommit` with 1483 tests and 0 failures.

Production `assignment_default` adoption remains disabled and unclaimed by
Phase 70. The next recommended phase is a production deployment plan with
production evidence thresholds, observation windows, rollback ownership, client
readiness checks, and operator approval. Organization catalog runtime migration
remains separate and must not be bundled into the production rollout plan.

## Phase 55 Rebrand Staging Closeout

Phase 55 removed the old technical namespace and public widget/integration
contract names. Staging now uses the Agentic Assistant Platform VE service,
database, token prefixes, widget global, data attributes, API path, and
integration header names only.

Closeout state on June 15, 2026:

- Phoenix `/up` returns `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
- Phoenix web container is healthy on port `34160` with image tag
  `104d2a19666978986c9198e66616a8fc2e2b48a3`.
- Rails `/up` returns the green health page on port `34159`.
- Rails web container is healthy with image tag
  `ce8c1417afdb0c7590531b822053f78e9378fc14`.
- Phoenix staging Postgres was recreated as
  `agentic_assistant_platform_ve_staging`; this was an intentional platform-only
  staging reset.
- Rails staging Postgres was not reset. Rails received the normal rebrand
  migration and one targeted widget-token rotation for store `1`.
- Phoenix was relinked with one tenant, one allowed Rails origin, one active
  widget key, one active integration key, one active e-commerce connection, and
  one catalog callback event from the final smoke.
- The Rails storefront renders `/widget/v1/embed.js` from the platform origin,
  uses `data-agentic-assistant-platform-*` selectors, and has no old widget data
  attributes.
- The rendered storefront widget token prefix is `aapv_wgt`; the catalog event
  callback token prefix is `aapv_int`. Do not paste raw token values into docs,
  shell history, logs, screenshots, traces, or committed artifacts.

## Phase 56 Next.js Server Search Handoff

Phase 56 adds a server-side Phoenix storefront search endpoint for the future
Next.js storefront integration:

- Phoenix staging origin: `http://82.39.186.26:34160`
- Next.js staging origin: `http://82.39.186.26:34161`
- Endpoint: `POST http://82.39.186.26:34160/api/v1/storefront/search`
- Required token type/scope: platform `integration` API key with
  `integration:catalog:read`
- Browser direct Phoenix search: out of scope

Suggested Next.js server env names:

```bash
PHOENIX_STOREFRONT_SEARCH_URL=http://82.39.186.26:34160/api/v1/storefront/search
PHOENIX_STOREFRONT_SEARCH_TOKEN=
PHOENIX_STOREFRONT_SEARCH_TIMEOUT_MS=2500
```

Keep `PHOENIX_STOREFRONT_SEARCH_TOKEN` server-only. Do not expose it through
`NEXT_PUBLIC_*`, rendered HTML, route payloads, browser logs, screenshots, or
traces. The Next.js server should use a short timeout, treat Phoenix search as a
progressive enhancement, and fall back to the current Rails-backed catalog/search
flow if Phoenix search is unavailable or returns an authorization/configuration
error.

Phase 56 RAG/widget QA is opt-in to avoid spending provider calls during normal
local validation:

```bash
PHASE56_WIDGET_RAG_QA=true \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
WIDGET_TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v \
npm --prefix .qa/web run test:phase-56-widget-rag
```

Expected safe output:

- `phase56_widget_rag` JSON summary with public tenant/session IDs only.
- `requestStatuses.config` contains `200`.
- `requestStatuses.sessionCreate` is `[201]`.
- `requestStatuses.turnStream` is `[200]`.
- `productCardCount` is greater than `0`.

Organization RAG QA requires an explicit organization fixture and token:

```bash
PHASE56_ORGANIZATION_RAG_QA=true \
PLATFORM_URL=http://82.39.186.26:34160 \
PHASE56_ORGANIZATION_PUBLIC_ID=org_... \
PHASE56_ORGANIZATION_WIDGET_TOKEN=aap_org_wgt_... \
PHASE56_FORBIDDEN_ORG_PRODUCT_TEXT="Zapatos rojos externo" \
npm --prefix .qa/web run test:phase-56-organization-rag
```

These smokes disable screenshots, traces, and videos. Do not paste raw widget,
organization widget, or integration token values into docs, shell history,
screenshots, traces, or committed artifacts.

Latest Phase 56 staging evidence:

- `PHASE56_WIDGET_RAG_QA=true npm --prefix .qa/web run
  test:phase-56-widget-rag`: passed on June 19, 2026 with one rendered product
  card, config/session/stream statuses `200/201/200`, and zero browser
  diagnostics.
- `npm --prefix .qa/web run test:phase-56-organization-rag`: skipped by
  default because organization fixture env was not provided.
- Storefront search smoke passed through
  `POST http://82.39.186.26:34160/api/v1/storefront/search` using a temporary
  `integration:catalog:read` key that was revoked by the same command. The
  response returned status `200`, one safe product result, retrieval mode
  `lexical`, and no token leakage.

Release observations:

- Direct `34160:4000` publishing still requires a short staging maintenance
  window for app swaps. A normal side-by-side boot collides on the bound port
  unless the old container is stopped first.
- The first Phase 56 deploy attempt against image
  `806cbc4461f6466783b798bb8bb64cd2bb0a926e` was rolled back because the app
  crashed when Bumblebee model loading failed during startup. The fixed image
  `967573eff279dfa9b3bd97a3ebabd6009172cde1` keeps Phoenix bootable and marks
  semantic RAG blocked if serving cannot start.
- The successful Phase 56 boot downloaded Bumblebee model artifacts into the
  container cache and then reported healthy. Subsequent semantic RAG checks
  reported `serving_state="running"` and `semantic_ready=true`.
- The Rails deploy used normal migrations and accessory restart only. No Rails
  database reset was performed.
- The immediate Rails rollback image before the rebrand deploy is
  `ghcr.io/loldlm1/spree_store_ve:66251ddb580172ff9171f9dc780e2cfc5c54b1c9`.
  Phoenix rollback across the service/database rename needs explicit operator
  review because Phase 55 intentionally removed old-name compatibility.
- The immediate Phoenix rollback image before Phase 56 is
  `ghcr.io/loldlm1/agentic_assistant_platform_ve:104d2a19666978986c9198e66616a8fc2e2b48a3`.

Final live smoke evidence:

```bash
AGENTIC_ASSISTANT_PLATFORM_STOREFRONT_URL=http://82.39.186.26:34159 \
AGENTIC_ASSISTANT_PLATFORM_EXPECTED_ORIGIN=http://82.39.186.26:34160 \
bin/agentic-assistant-platform-widget-smoke
```

Expected result:

- `PASS widget.script`
- `PASS widget.config status=200`

Run the read-only Rails contract and optional callback smoke with the live store
source ID:

```bash
set -a
source ./.env.kamal.staging
set +a

AGENTIC_ASSISTANT_PLATFORM_STORE_BASE_URL=http://82.39.186.26:34159 \
AGENTIC_ASSISTANT_PLATFORM_SOURCE_STORE_ID=tienda_demo_1 \
bin/agentic-assistant-platform-contract-smoke
```

Expected result:

- `PASS contract.health status=200`
- `PASS contract.profile status=200`
- `PASS contract.products status=200`
- `PASS contract.policies status=200`
- `PASS contract.live_facts status=200`
- `PASS catalog.callback status=202`

## Phase 52 Workflow Reliability QA

Phase 52 verifies the public widget workflow trail, owner-only prompt preview,
safe reasoning metadata projection, sanitized exports, and staging release
handoff. Keep screenshots, traces, and video disabled for these live checks.

Run the non-provider storefront shell smoke first:

```bash
BASE_URL=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v \
npm --prefix .qa/web exec playwright test \
  tests/staging-widget.spec.mjs \
  --project=chromium \
  --reporter=dot
```

Run one fresh live widget workflow only when a new provider-backed QA turn is
intended:

```bash
PHASE51_STAGING_CORRELATION=true \
WIDGET_TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
npm --prefix .qa/web run test:admin-staging-correlation
```

For release checks that should not spend another provider request, reuse the
safe public session ID:

```bash
PHASE51_STAGING_CORRELATION=true \
PHASE51_STAGING_SESSION_ID="${PHASE51_STAGING_SESSION_ID:?set safe public session id}" \
WIDGET_TENANT_PUBLIC_ID=ten_b_4zorHBybq1pf-v \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
npm --prefix .qa/web run test:admin-staging-correlation
```

Expected Sprint 8 signals:

- Fresh widget live mode creates a new `chat_sess_*` and `chat_turn_*`.
- The widget shows a workflow trail and never exposes retry while the turn is
  running or after terminal success.
- Admin turn audit shows prompt evidence and owner-only reveal previews in
  deterministic or redacted states.
- Attempt inspector and attempt export show safe reasoning fields such as
  `reasoning_effort`, `reasoning_exclude`, and `reasoning_policy`.
- Session, turn, attempt, and analytics exports remain sanitized: no widget,
  integration, admin tokens, authorization headers, raw prompts, provider
  bodies, hidden reasoning, or full transcripts.
- The historical failed session `chat_sess_ZdCbL0CvnkL_vqhV5tBiOgzu` remains
  diagnostic evidence and should not be reused or mutated by fresh widget QA.

## Phase 50 Real Widget QA

Use the dedicated opt-in test for a single real Rails storefront workflow:

```bash
BASE_URL=http://82.39.186.26:34159 \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
WIDGET_TENANT_PUBLIC_ID=ten_g6PuNsp2Cjaz4cpT \
WIDGET_LIVE_RETRY_QA=true \
npm --prefix .qa/web run test:live-widget
```

The test intentionally:

- Reuses the low-privilege widget token already rendered by Rails.
- Sends exactly one concrete synthetic catalog request.
- Never clicks the manual retry action.
- Observes `[data-action='retry-turn']` from send through terminal success.
- Requires a non-empty assistant response and at least one product card.
- Records only public session ID, status codes, retry observation, and
  sanitized browser error counts.
- Disables screenshots, traces, and video because the live storefront frame
  receives a real low-privilege widget token.

Before the live run, execute the non-provider shell checks:

```bash
cd .qa/web
BASE_URL=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
npx playwright test \
  tests/staging-widget.spec.mjs \
  --project=chromium \
  --reporter=dot
```

After a live run, correlate the emitted `chat_sess_*` ID through
`AgenticAssistantPlatformVe.AdminOperations.chat_session_audit/2`. Print only safe IDs,
statuses, route labels, execution modes, retry decisions, counts, latency,
tokens, cost, and AgentMemory attempt-runtime summaries. Do not print the
transcript, raw prompt, assistant answer, request/response bodies, headers,
tokens, credentials, or hidden reasoning.

OpenAI strict JSON Schema objects with `additionalProperties: false` must list
every declared property in `required`. Represent optional values with nullable
types, for example `["string", "null"]`, rather than omitting the property from
`required`. A provider HTTP `400` mentioning an invalid response schema is a
contract defect and should be fixed before treating the widget retry CTA as a
frontend-state problem.

## Phase 51 Admin Correlation QA

The Phase 51 staging test combines one explicit live widget request with an
owner-only admin investigation. Keep `ADMIN_EMAIL`, `ADMIN_PASSWORD`, and
`OPENROUTER_VALIDATION_TENANT_PUBLIC_ID` in the environment. Do not put their
values or generated public correlation IDs in commands, reports, screenshots,
traces, or committed files. Use only the reviewed synthetic catalog prompt in
the test; never substitute real customer text.

```bash
cd .qa/web
PHASE51_STAGING_CORRELATION=true \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
npm run test:admin-staging-correlation
```

The live mode:

- Reads the low-privilege widget token from the Rails embed and immediately
  replaces its DOM attribute with `[redacted]`.
- Sends exactly one bounded synthetic catalog request.
- Requires a non-empty catalog-card response and no retry CTA.
- Correlates only safe identifiers and aggregate facts through global, tenant,
  session, turn, attempt, prompt-evidence, analytics, and export views.
- Reads downloads in memory, checks them for token and authorization patterns,
  deletes them, and keeps screenshots, traces, and video disabled.

For an admin-only confirmation after a deploy, reuse the safe public session ID
in an environment variable. This does not issue another provider request:

```bash
cd .qa/web
PHASE51_STAGING_CORRELATION=true \
PHASE51_STAGING_SESSION_ID="${PHASE51_STAGING_SESSION_ID:?set safe public session id}" \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
npm run test:admin-staging-correlation
```

The June 7, 2026 closure run completed one live workflow with four persisted
attempts, no retry CTA, and no browser/request failures. The admin-only rerun
passed the same investigation and safe-export path without additional provider
spend.

## Sprint 16 Staging DB Reset

Sprint 16 adds a deployed-image reset path for the Phoenix staging database
only. It intentionally drops the Agentic Assistant Platform VE Phoenix database,
recreates it from migrations, and seeds only the global LLM model catalog
baseline. It does not reset, drop, migrate, truncate, or otherwise modify the
Spree Rails staging database. It does not create tenants, widget tokens,
origins, e-commerce connections, conversations, labels, transcripts, usage
rows, or synthetic dashboard history.

Owner bootstrap is still separate from seed data, but `bin/reset` now runs it
from `ADMIN_EMAIL` and `ADMIN_PASSWORD` after migrations and model seed so the
admin dashboard is usable immediately. Tenant/storefront/e-commerce setup is
owner-managed after deploy through the admin workflow or future explicit setup
tooling.

Before running `bin/bootstrap` or `bin/reset`, ensure Kamal secrets provide
`ADMIN_EMAIL` and `ADMIN_PASSWORD`. Do not set `ADMIN_ROLE`; release bootstrap
always creates or updates an `owner`.

For non-destructive production or staging setup, use the release bootstrap
command after deploy. It runs `migrate -> seed LLM models -> bootstrap owner`
without dropping the database:

```bash
kamal app exec -d staging -q -p "bin/bootstrap"
```

Recommended reset sequence after deploying the reset-capable image:

```bash
kamal app stop -d staging
kamal app exec -d staging -q -p "bin/reset"
kamal app start -d staging
```

Do not copy bootstrap credentials, provider keys, widget tokens, integration
tokens, or e-commerce credentials into reports or shell transcripts.

After reset, verify clean state without printing secrets:

```bash
curl -fsS http://82.39.186.26:34160/up

kamal app exec -d staging --reuse \
  "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); import Ecto.Query; alias AgenticAssistantPlatformVe.Repo; IO.inspect(%{users: Repo.aggregate(AgenticAssistantPlatformVe.Accounts.User, :count), owners: Repo.aggregate(from(u in AgenticAssistantPlatformVe.Accounts.User, where: u.role == \"owner\"), :count), tenants: Repo.aggregate(AgenticAssistantPlatformVe.Tenants.Tenant, :count), widget_keys: Repo.aggregate(AgenticAssistantPlatformVe.ApiKeys.ApiKey, :count), ecommerce_connections: Repo.aggregate(AgenticAssistantPlatformVe.Ecommerce.ConnectionSetting, :count), openrouter_models: Repo.aggregate(AgenticAssistantPlatformVe.LLM.OpenRouterModel, :count), selectable_routes: length(AgenticAssistantPlatformVe.LLM.OpenRouterCatalog.tenant_selectable_route_ids()), chat_sessions: Repo.aggregate(AgenticAssistantPlatformVe.Chat.Session, :count), chat_turns: Repo.aggregate(AgenticAssistantPlatformVe.Chat.Turn, :count), chat_messages: Repo.aggregate(AgenticAssistantPlatformVe.Chat.Message, :count), llm_attempts: Repo.aggregate(AgenticAssistantPlatformVe.LLM.Attempt, :count), usage_events: Repo.aggregate(AgenticAssistantPlatformVe.Usage.Event, :count)})'"
```

Expected immediate clean reset counts are one owner user and zero tenants,
widget keys, e-commerce connections, chat sessions, turns, messages, attempts,
and usage events. `openrouter_models` and `selectable_routes` should be
non-zero. After a platform-only reset, recreate the Rails tenant, origin,
widget key, e-commerce connection, and integration event key before running the
Rails storefront widget and contract smokes.

## Phase 47 Planned Tool Answer QA

Phase 47 makes `planned_tool_answer` the canonical planner-led widget runtime.
Tenant settings no longer expose native tool round caps. The server owns the
fixed budget:

- `initial_plan`: first planner decision, no tool evidence yet.
- `evidence_review`: planner review after server-side evidence/tool results.
- `terminal_decision`: final planner decision when no more useful tool attempt
  is allowed or when the next step must be clarification/final answer.

Reaching the fixed cap is not an error by itself. After `initial_plan`, at most
one materially refined tool attempt may be requested from `evidence_review`.
When the cap is reached, the workflow must either answer with explicit
limitations or ask the minimum useful clarification. Treat a turn as timed out
only when provider/backend timing metadata shows a receive timeout, provider
timeout, failed worker, or public stream deadline. A successful
`terminal_decision` with limitations is intentional bounded behavior, not a
stuck workflow.

Expected safe audit shape:

- Workflow contract: `planned_tool_answer`.
- Planner stages: `initial_plan`, optional `evidence_review`, and optional
  `terminal_decision`.
- Prompt layers include XML-rendered stage policy/context names such as
  `planner_stage`, `evidence_review_context`, `terminal_decision_context`,
  `planner_grounding`, `planner_recent_transcript`, and `workflow_state`.
- Evidence review shows compact product evidence only: evidence id, title,
  short description excerpt, VES/USD price references when available,
  availability, and bounded match signals.
- Widget progress may show bounded `tool_activity_text`, but it must not be
  stored as a permanent assistant message.

Compact staging commands:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.tool_smoke_dry_run(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"

kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.run_tool_smoke(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

Before spending live provider requests on the corpus path, dry-run the query
fitness and evidence-budget regressions:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --corpus hardware_store_niche_probe_v1 \
  --corpus evidence_budget_regression_v1 \
  --daily-attempt-limit 80
```

Review safe report fields only. The relevant Phase 47 signals are
`query_fitness_review`, `workflow_bound_compliance`, `planner_stages`,
`evidence_judgements`, `query_revision_count`, `server_retrieval_statuses`,
`max_planner_attempts_used <= 3`, `max_tool_round_count <= 3`, and
`route_diagnostics` when tenant route mode is used.

Route-order smoke should use tenant widget routes when validating release
readiness. Dry-run before spending provider requests and keep route lists
bounded for cost control:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --tool-smoke \
  --tenant-routes \
  --tenant-route-limit 2 \
  --daily-attempt-limit 80 \
  --rpm-limit 5
```

Live route-order runs should print one compact `route_diag` line per used
route. Review only route index/count, route id or model, attempt counts,
success/failure counts, timeout and fallback counts, token totals, provider
actual cost micros, and failure categories. Do not paste raw prompts, customer
messages, provider payloads, headers, credentials, widget tokens, or hidden
reasoning into handoffs.

## Phase 49 Unified Attempt Runtime QA

Phase 49 moves strict structured-output retry/fallback ownership into
`LLM.AttemptRuntime` and `LLM.AttemptRetryPolicy`. Staging QA should prove that
manual retry is no longer required for normal retryable contract failures in
live chat phases or AgentMemory specialist attempts.

Before spending provider requests, dry-run with the active staging tenant,
OpenRouter tenant routes, and a bounded route limit:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --corpus general_store_baseline_v1,general_store_long_chat_service_v1 \
  --tenant-routes \
  --tenant-route-limit 2 \
  --daily-attempt-limit 120 \
  --rpm-limit 30
```

Then execute the same bounded run only when the dry-run budget fits the tenant
daily OpenRouter cap:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --corpus general_store_baseline_v1,general_store_long_chat_service_v1 \
  --tenant-routes \
  --tenant-route-limit 2 \
  --daily-attempt-limit 120 \
  --rpm-limit 30 \
  --execute
```

Review only safe report fields under `/tmp/assistant_evaluation/`:

- `attempt_runtime_review.totals.same_route_retry_attempts`
- `attempt_runtime_review.totals.same_route_retry_decisions`
- `attempt_runtime_review.totals.ordered_route_fallback_attempts`
- `attempt_runtime_review.totals.ordered_route_fallback_decisions`
- `attempt_runtime_review.totals.strict_response_format_attempts`
- `attempt_runtime_review.totals.tool_call_attempts`
- `attempt_runtime_review.totals.agent_memory_attempts`
- per-case `attempt_runtime_diagnostics.rows[*].execution_mode`
- `staging_baseline.latest_sessions[*].agent_memory_attempt_runtime`

The expected distinction is strict planner/final/memory attempts with
`execution_mode="strict_response_format"` and native tool attempts with
`execution_mode="tool_call"`. Tool attempts must not be counted as strict
response-format attempts. If retry/fallback is forced or simulated, the failed
decision row should expose only normalized labels such as `invalid_json`,
`invalid_shape`, `timeout`, or `missing_required_fields`, and the fallback route
row should expose `retry_policy="ordered_route_fallback"`.

The QA report and handoff must not include raw prompts, raw customer messages,
raw provider request/response bodies, authorization headers, provider keys,
widget tokens, integration/admin tokens, session tokens, or hidden reasoning.

## Phase 50 Widget Retry State QA

Phase 50 adds a deterministic local widget smoke for failed-to-completed turn
reconciliation. Run it locally first against a development server:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"
BASE_URL=http://localhost:4000 npm run test:retry-state
```

The staging variant is opt-in because it sends one live synthetic message. It
does not click the retry action or send a second prompt. It reads the
low-privilege widget token from the Rails embed and must not serialize browser
artifacts:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"

BASE_URL=http://82.39.186.26:34159 \
WIDGET_ORIGIN=http://82.39.186.26:34159 \
WIDGET_TENANT_PUBLIC_ID=ten_g6PuNsp2Cjaz4cpT \
WIDGET_LIVE_RETRY_QA=true \
npm run test:live-widget
```

`WIDGET_TEST_PROMPT` is optional and should contain only synthetic QA content.
The smoke validates that the configured tenant/token match the storefront
embed, waits for the single workflow cycle to finish, and requires the final
assistant message to have no retry CTA. Keep reports to pass/fail counts,
failed test names, first useful errors, and failure artifact paths. Never paste
the token, authorization headers, provider payloads, or real customer content
into the report.

Phase 47 staging checklist:

- Happy path: a clear product-discovery prompt completes through
  `initial_plan -> tools -> evidence_review -> final_answer`.
- False-positive RAG sufficiency: a vague or mismatched catalog prompt does not
  accept five returned products blindly; `evidence_review` judges query/evidence
  fit.
- Refined query: a second tool attempt happens only when the revised normalized
  query is materially different from prior queries.
- Cap reached: the next planner stage is `terminal_decision`; no extra tools
  run, and the customer answer states limitations or asks one focused
  clarification.
- Clarification: missing intent or product constraints produce the minimum
  useful question instead of repeated tool attempts.
- Admin audit UI: prompt manifests are readable as XML layers, planner outputs
  remain JSON-schema validated, and reports reference safe public ids
  (`chat_sess_*`, `chat_turn_*`, attempt ids) instead of raw transcripts,
  prompts, provider payloads, credentials, or tokens.

## Phase 46 Dynamic OpenRouter Model Catalog QA

Phase 46 makes the OpenRouter model catalog the source of truth for live
OpenRouter routes. Tenants consume only enabled, `validated` rows from
`open_router_models`; admin-entered tenant route ids that are pending, failed,
discarded, disabled, unknown, or still using the removed direct Cerebras route
must be rejected by the LLM routing form and cleaned from saved tenant settings
when a validated model is later disabled or discarded.

The global admin workflow is:

1. Open Platform admin and go to **OpenRouter models**.
2. Add a model id without the `openrouter/` route prefix, for example
   `vendor/model-name`.
3. Let the Oban validation worker run, or click **Retry** for a failed model
   that still has attempts remaining.
4. Inspect the safe validation report. It should show the six admission gates:
   `metadata`, `strict_planner_schema`, `strict_evidence_review_schema`,
   `strict_final_answer_schema`, `native_tool`, and `real_workflow`.
5. Inspect **Provider ranking** for eligible endpoints, excluded endpoints,
   score components, selected provider names, and missing metrics. The UI must
   never expose raw endpoint payloads, raw prompts, raw provider responses,
   widget tokens, admin/integration tokens, or hidden reasoning.
6. Use **Disable** when a route should stop being tenant-selectable. Route
   cleanup should remove it from tenant widget settings through the
   `OpenRouterRouteCleanupWorker`.

Sprint 9 splits validator responsibilities so staging signoff is less brittle:
`native_tool` proves that the model can emit a native OpenRouter tool call, while
the default `real_workflow` gate proves the exact model can complete the
planner/final-answer runtime path with strict structured outputs and
`hidden_model_fallback_count = 0`. The separate storefront widget QA remains the
proof for the tenant route order completing planner/tool/final phases together.
When the weighted provider profile degrades because compatible endpoints lack
full scoring metrics, validation still sends an OpenRouter `only`/`order` list
from the compatible endpoint slugs instead of allowing unrelated endpoints.

Provider profile meanings:

- `none`: send OpenRouter hard safety/compatibility rules only:
  `require_parameters=true`, provider fallbacks allowed, and provider data
  collection controlled by runtime config. Do not send a provider `order` or
  `only` list.
- `weighted`: use persisted eligible provider endpoints for the exact model and
  send ranked provider `order`/`only` lists. Ranking uses input price, output
  price, p90 latency, and p90 throughput. If no fully scored eligible endpoint
  exists, runtime degrades to `none` and records the degraded profile in safe
  metadata.
- Historical aliases are still normalized for compatibility:
  `capability_only` -> `none` and `capability_throughput_price` -> `weighted`.

Use these compact staging checks after deploying a Phase 46 build. They print
only counts, model ids, route ids, statuses, and safe validation metadata.

`OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS` limits explicit validation workflow
attempts per tenant/day. It is separate from the catalog retry limit, which
still discards a failed model after three validation attempts.

```bash
curl -fsS http://82.39.186.26:34160/up

kamal app details -d staging

kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); alias AgenticAssistantPlatformVe.LLM.OpenRouterCatalog; IO.inspect(%{catalog_count: length(OpenRouterCatalog.list_models()), default_route_ids: OpenRouterCatalog.default_route_ids()})'"
```

To add a known-good model through the same context path used by the admin page,
run the command below with an agreed model id. Prefer a model not already in the
catalog so the test proves the pending-to-validated lifecycle. Do not paste
provider keys into the command or logs.

```bash
GOOD_MODEL_ID="vendor/known-good-model"

kamal app exec -d staging --reuse "env -u PHX_SERVER GOOD_MODEL_ID=$GOOD_MODEL_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); model_id = System.fetch_env!(\"GOOD_MODEL_ID\"); IO.inspect(AgenticAssistantPlatformVe.LLM.OpenRouterCatalog.add_model(model_id, enqueue_validation?: true))'"
```

Use the admin page or a safe release eval to confirm the worker moved the model
to `validated` and the latest validation run contains all six gates. This eval
does not print prompts, provider bodies, or endpoint snapshots.

```bash
GOOD_MODEL_ID="vendor/known-good-model"

kamal app exec -d staging --reuse "env -u PHX_SERVER GOOD_MODEL_ID=$GOOD_MODEL_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); {:ok, model} = AgenticAssistantPlatformVe.LLM.OpenRouterCatalog.fetch_model_by_model_id(System.fetch_env!(\"GOOD_MODEL_ID\")); report = AgenticAssistantPlatformVe.LLM.OpenRouterValidationReport.for_model(model); IO.inspect(Map.take(report, [:model_id, :status, :attempt_count, :failure_code, :selected_provider_names, :steps, :provider_ranking_summary]))'"
```

For a known-bad or likely-problematic model, expect `validation_failed` or
eventual `discarded` with a safe failure code such as
`metadata_model_not_found`, `metadata_no_compatible_endpoints`,
`strict_planner_schema_failed`, `strict_evidence_review_schema_failed`,
`strict_final_answer_schema_failed`, `native_tool_failed`, or
`workflow_gate_failed`.

```bash
BAD_MODEL_ID="vendor/known-bad-model"

kamal app exec -d staging --reuse "env -u PHX_SERVER BAD_MODEL_ID=$BAD_MODEL_ID bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); model_id = System.fetch_env!(\"BAD_MODEL_ID\"); IO.inspect(AgenticAssistantPlatformVe.LLM.OpenRouterCatalog.add_model(model_id, enqueue_validation?: true))'"
```

After model admission QA, confirm tenant routing and the widget path:

1. Open the active tenant in Platform admin.
2. In **LLM routing**, set **Response mode** to live routes.
3. Save only route ids returned by `OpenRouterCatalog.default_route_ids/0`.
4. Try saving one pending/failed/disabled route id and confirm the form rejects
   it without losing the current valid order.
5. Run one storefront widget turn from `http://82.39.186.26:34159`.
6. Open the resulting safe strict-schema report and confirm planner/tool/final
   phases completed, `planner_stages` includes the expected stage sequence,
   provider strategy is expected, and `hidden_model_fallback_count = 0`.

Run the compact browser smoke against the deployed admin surface:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"
npm ci
npx playwright install chromium
BASE_URL=http://82.39.186.26:34160 \
ADMIN_EMAIL="$ADMIN_EMAIL" \
ADMIN_PASSWORD="$ADMIN_PASSWORD" \
npm test -- --project=chromium tests/admin-openrouter-models.spec.mjs
```

Report only pass/fail counts, failed test names, first useful error line, and
artifact paths. Do not include screenshots or traces unless a failure requires
them for diagnosis.

## Phase 17 Widget Recovery And Signoff

The current staging widget install has three separate credential classes:

- Browser widget token: Platform `widget` token with `widget:chat`, rendered by Spree in the storefront snippet. This is browser-safe but still origin-restricted and stored in Platform as a digest.
- E-commerce read token: Spree-side token used by Platform for read-only catalog, policy, and live-fact calls. This must never be rendered in HTML or JavaScript.
- Catalog event token: Platform `integration` token used by Spree for store-to-platform catalog event callbacks. This is server-only and must never be rendered in HTML or JavaScript.

If the storefront shows `No disponible` or the platform returns `401` for widget config:

1. In platform admin, open the tenant detail page and confirm the storefront origin is active. For staging the origin is `http://82.39.186.26:34159`.
2. In platform admin, create or rotate a `widget` token for the tenant. Copy the raw token only during the one-time reveal.
3. In the Spree operator admin, update the platform widget token for the store. Do not place integration or e-commerce tokens in the widget token field.
4. Run the platform tenant detail **Widget diagnostics** panel with the storefront origin and pasted widget token. The diagnostic should report `Widget install is valid.`
5. Run the Rails redaction-safe smoke from the Spree repo:

```bash
cd /home/loldlm/rails_projects/spree_store_ve
AGENTIC_ASSISTANT_PLATFORM_STOREFRONT_URL=http://82.39.186.26:34159 bin/agentic-assistant-platform-widget-smoke
```

Expected compact output shape:

```bash
PASS widget.script src=http://82.39.186.26:34160/widget/v1/embed.js tenant=ten_... token=aapv_wgt_...last4
PASS widget.config status=200 enabled=true label=Asistente_IA prompts=3 position=bottom_right
```

For a direct Platform config check without echoing the token, read it silently:

```bash
read -rsp "Widget token: " WIDGET_TOKEN
printf "\n"
curl -fsS \
  -H "Authorization: Bearer ${WIDGET_TOKEN}" \
  -H "X-Widget-Parent-Origin: http://82.39.186.26:34159" \
  "http://82.39.186.26:34160/api/v1/widget/config?tenant_public_id=ten_g6PuNsp2Cjaz4cpT" \
  | jq '{enabled: .config.enabled, label: .config.launcher_label, prompts: (.config.suggested_prompts | length), position: .config.position}'
unset WIDGET_TOKEN
```

Expected meanings:

- `200`: token, tenant, origin, and widget settings are aligned.
- `401`: token is missing, stale, revoked, wrong type, wrong tenant, missing required scope, tenant disabled, or origin rejected. Use Platform admin diagnostics for the safe reason.
- `403`: preflight or frame/origin policy failed before widget auth. Confirm exact origin and frame CSP.
- `429`: widget auth or session/message rate limit was reached. Wait for the retry window and check for repeated bad tokens.

After a Platform widget asset deploy, run the compact Playwright smoke:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/assets"
npm run typecheck

cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"
npm ci
npx playwright install chromium
BASE_URL=http://82.39.186.26:34159 npm test -- --project=chromium
```

The smoke should verify one script, one iframe, successful config, compact closed launcher, prompts, rounded desktop/tablet panel, phone bottom sheet, short-viewport composer visibility, and route/context refresh behavior. It captures screenshots only on failure and keeps Playwright traces disabled so DOM snapshots do not store widget tokens.
The widget smoke also includes a mocked provider `assistant_rate_limited`
scenario that confirms provider cooldown copy, disabled retry countdown, and
retry-after behavior without consuming live LLM quota.

Manual screenshot checklist for operator QA:

- Desktop: compact launcher when closed, expanded label on hover/focus, rounded open panel, prompts visible after config.
- iPhone SE: compact launcher, bottom-sheet open mode, reachable close control, composer visible.
- Tablet portrait: floating rounded panel, not full-screen phone mode.
- Short keyboard-like viewport: composer and send button remain inside the visible widget frame.
- Route navigation: no duplicate widget iframes and no repeated full boot copy after the first valid config load.

Do not include raw tokens, e-commerce credentials, provider prompts, customer messages, or server-only admin/integration tokens in screenshots, logs, or smoke output.

## Phase 21 Assistant QA

Use explicit response mode plus workflow contract, not blended runtime profiles:

- `Response mode = Demo response`: deterministic widget smoke with no provider quota.
- `direct_answer`: one-step baseline.
- `planned_tool_answer`: structured planner, app-owned `WorkflowState`, optional
  native OpenRouter tool orchestration when the selected route supports it, then
  strict final answer. Demo, free, and non-native routes use the same public
  contract but run planner-to-final without the removed structured server-tools
  branch.

`planned_tool_answer` is the canonical planned workflow for new QA. Legacy
`planned_answer` data should normalize to `planned_tool_answer`.

Before formal evaluation, confirm semantic RAG is healthy and the tenant has an
enabled assistant expertise profile. The default harness is `6` assistant cases.
Non-native planned turns use one planner request plus one final-answer request.
Native OpenRouter planned turns use the fixed Phase 47 budget: `initial_plan`,
optional tool evidence plus `evidence_review`, and optional
`terminal_decision`. Larger authorized runs can expand to `30+` bounded
attempts when the selected route and daily attempt budget support that fixed
workflow ceiling.

## Phase 20 Strict Model Admission

Before adding a model route to tenant-visible live QA, audit the exact route
rather than trusting family-level capability claims:

```bash
mix llm.model_audit --model nvidia/nemotron-nano-9b-v2:free
mix llm.model_audit --model nvidia/nemotron-3-super-120b-a12b:free
```

The report separates model-level support from endpoint-level support. A metadata
pass is necessary but not sufficient; the route still needs one explicit strict
live probe with the app's real combined request shape before it is approved:

```bash
mix llm.model_audit --model nvidia/nemotron-3-super-120b-a12b:free --execute-probe
```

Only run `--execute-probe` when the operator has reserved quota. The command
prints safe status, token counts, error type, and safe failure class only. It
must never print prompts, response text, keys, or provider payloads.

## Phase 33 Structured Output Audit QA

For strict structured-output failures, first inspect the admin attempt row
instead of guessing from the model text. A healthy strict attempt should show
safe diagnostics like:

- `structured=strict`
- `schema=<name>@<short_hash>`
- `response_format=true`
- `tools=false`
- OpenRouter `require_params=true` when the route depends on provider parameter
  support

If `contract=invalid_json` or `contract=blank_answer_text` appears with strict
proof present, classify it as a provider/schema conformance issue for that
route/settings combination. If strict proof is absent, fix request construction
or route policy first.

Use the bounded probe before larger live-widget QA:

```bash
mix assistant.structured_probe --provider cerebras --schema planner
mix assistant.structured_probe --provider cerebras --schema planner --execute
mix assistant.structured_probe --provider cerebras --schema planner --no-reasoning --execute
mix assistant.structured_probe --provider openrouter --schema planner --model openai/gpt-oss-120b --execute
mix assistant.structured_probe --provider openrouter --schema final_answer --model openai/gpt-oss-120b
mix assistant.structured_probe --provider openrouter --schema final_answer --model openai/gpt-oss-120b --execute
mix assistant.structured_probe --provider openrouter --schema all --model openai/gpt-oss-120b --matrix
mix assistant.structured_probe --provider openrouter --schema all --models openai/gpt-oss-120b,openai/gpt-oss-20b,google/gemma-4-26b-a4b-it --matrix
```

Cerebras manual QA must stay at or below `5 RPM`; do not run probes in parallel.
The probe prints safe route metadata, schema hash, token counts, response hash,
latency, content/reasoning/refusal shape, and failure labels only. It must
never print raw prompts, raw response text, provider payloads, provider keys,
widget tokens, customer messages, or
hidden reasoning.

Sprint 6 staging probes on 2026-05-22 showed Cerebras passing planner and
final-answer strict schemas after the prompt evidence reshaping. Paid
OpenRouter `openai/gpt-oss-120b` still failed both planner and final-answer
strict probes with HTTP 404 `route_admission_failed` while
`response_format=true`, `strict=true`, `tools=false`, and
`provider.require_parameters=true` were present. Treat that as OpenRouter route
admission failure. Sprint 7 narrowed the issue to request parameter
compatibility: the app must send OpenRouter `max_tokens` instead of
`max_completion_tokens` for this route, and paid OpenRouter policy must not
carry default `max_price` blockers. After the Sprint 7 adapter/policy patch,
staging app-level probes passed on paid OpenRouter `openai/gpt-oss-120b` for
both planner and final-answer schemas with strict structured output and
low/excluded reasoning. The first four-turn dual-provider widget workflow QA
then exposed the old normal `500` output-token ceiling on complex catalog
turns. `eb0b3fe` raises the configurable LLM/provider/probe output budget to
`2,000`; the follow-up staging QA passed for Cerebras and OpenRouter with
planner-only greetings plus catalog planner/tool/final-answer turns.

Sprint 8 adds a paid OpenRouter strict-schema route matrix runner. Use it before
changing ordered paid routes:

```bash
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

The 2026-05-30 Sprint 8 paid matrix produced 24/24 strict-schema passes, with
raw strict success 12/12 and healed strict success 12/12. No
`missing_message_content`, `finish_reason=length`, or strict schema failure
labels were observed. The recommended next staging route order was
`openrouter/google/gemini-3.1-flash-lite`,
`openrouter/deepseek/deepseek-v4-flash`, then
`openrouter/openai/gpt-oss-120b`.

Sprint 10 deployed the Phase 45 cleanup to staging and promoted that route order
for tenant `ten_g6PuNsp2Cjaz4cpT`. The deployed staging matrix passed 12/12 paid
strict-schema attempts, with raw strict success 6/6 and healed strict success
6/6. No strict-schema failure labels were observed. One real storefront widget
`/turns/stream` interaction also completed, and safe audit for
`chat_sess__9oGxgHRnm146i1WtZVi6y7P` showed strict schema request flags,
Response Healing plugin proof, selected provider `Google`, and
`hidden_model_fallback_count = 0`.

The current post-completion route audit admits `minimax/minimax-m2.7` and moves
the measured staging order to `openrouter/deepseek/deepseek-v4-flash`,
`openrouter/minimax/minimax-m2.7`,
`openrouter/google/gemini-3.1-flash-lite`, then
`openrouter/openai/gpt-oss-120b`.

OpenRouter fallback-model settings are removed. Production OpenRouter widget
settings should use ordered route ids directly, planner reasoning `medium`,
final-answer minimum `medium`, final-answer maximum `high`, and provider policy
`capability_throughput_price` unless a route-specific probe says otherwise. The
backend turn watchdog should mark rare stale queued/running turns failed before
the 120 second public stream guard. Admin turn/session audits now include
sanitized structured-output JSON rows for seven days; use those rows to inspect
validated planner/final JSON without reading raw provider responses.
Paid OpenRouter routes use model-partitioned price sorting within each explicit
route. Provider slugs that fail live strict-output probes can be denied with app
config `provider_ignores`, but current Phase 45 guidance requires repeated
strict-contract failures plus a rollback note before adding a deny rule.
Live provider calls are also guarded by an app-side timeout shorter than the
backend turn deadline, so stuck provider requests should fail and audit the LLM
attempt before the public 120 second stream guard.

## Phase 20 Cerebras Strict QA

When OpenRouter Free routes do not satisfy the strict runtime contract, use
Cerebras as the staging strict QA provider:

```bash
CEREBRAS_API_KEY=...
CEREBRAS_MODELS=gpt-oss-120b
```

The tenant-visible model selector stores `cerebras/gpt-oss-120b`, but the
provider request sends `model: "gpt-oss-120b"` to Cerebras. The deploy config
passes `CEREBRAS_MODELS=gpt-oss-120b` and expects `CEREBRAS_API_KEY` as a
server-only secret.

Cerebras has a provider-specific JSON Schema subset. The app removes
provider-unsupported `maxItems` from the Cerebras request schema and keeps the
selected-card limit enforced by the local presentation validator.
Cerebras also rejects `tools` and `response_format` in the same request. The
current planned workflow avoids that incompatibility by keeping provider tools
disabled for non-native routes: the planner returns a structured decision,
`WorkflowState` carries the safe handoff, and the final answer uses strict JSON
with tools disabled. Use a paid OpenRouter route when native tool orchestration
itself is under test.

For manual QA:

1. Open the tenant in Platform admin.
2. Set `Response mode` to `Live routes`.
3. Set `Workflow contract` to `Planned answer`.
4. Put `cerebras/gpt-oss-120b` first in `Ordered LLM routes`.
5. Run a small smoke first, then expand only if the first attempts expose
   actionable failures.

Do not configure Gemini for this phase. It remains disabled until its project
billing/free-tier state is intentionally verified.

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

For manual storefront QA:

1. Use `direct_answer` first to inspect the one-step baseline.
2. Switch to `planned_tool_answer` / `Planned answer` to compare the same questions
   with planner-guided reasoning. Use a paid OpenRouter route when the native
   tool-orchestrator path is the thing being tested.
3. Ask one discovery, one comparison, and one missing-fit prompt per pass.
4. Record whether the answer is grounded, niche-aware, plain text, read-only,
   and honest when no suitable catalog evidence exists.

Keep the remaining manual QA budget after the formal run visible before opening
the storefront widget for demos or operator review.

## Phase 23 Long Conversation Compaction And Economics QA

Phase 23 makes required context compaction part of the chat turn. When a chat
crosses the configured context budget, the platform should run a structured
compaction request before planner/final-answer work, then continue with the
structured summary plus recent redacted messages.

For manual QA:

1. Open the tenant in Platform admin.
2. Set `Context budget` to `App default (8k)`, `16k`, or `32k` for the pass.
3. Run one linked long chat per budget. Do not compare budgets using many short
   unrelated chats.
4. Inspect `Chat session audit` and confirm:
   - workflow steps show `compaction` before planner/answer when forced,
   - current summary contract is `structured_compaction_v1`,
   - local fallback is not used unless explicitly testing degraded behavior,
   - no raw prompts, raw transcripts, tokens, or credentials are shown.
5. Use `Usage observations` on the tenant page to compare observed
   mean/P50/P90/P95 token use and compaction overhead.
6. Open `/admin/economics` to run pricing scenarios, edit provider/model costs,
   set `Margin benefit %`, and inspect Starter/Growth/Pro `total messages`.

The calculator is a live what-if workspace backed by global saved scenarios.
Activity/chat cost fields are historical attempt-time snapshots and should not be
confused with current calculator scenarios. A customer-facing `Pro` unlimited
offer still requires internal fair-use and abuse review.

## Phase 25 Conversation Context Smoke QA

Phase 25 keeps provider calls stateless while making application-owned context
explicit. The session page now shows only the last `5` stored sanitized
client/assistant turns, and each turn audit shows the exact safe planner/final
prompt manifests used historically.

For the bounded linked-chat smoke:

1. Confirm the tenant expertise profile is enabled and semantic RAG is healthy.
2. Dry-run the small one-session smoke before spending provider requests:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --context-smoke
```

## Phase 28 Tenant Expertise QA

Before changing a staging tenant profile, record only aggregate expertise size
signals from the admin prompt preview: planner tokens/chars, final-answer
tokens/chars, and whether either layer was trimmed. Do not copy full prompts,
customer messages, provider payloads, or secrets into notes.

The Phase 28 profile should use the renamed fields:

- Store domain
- Customer segments
- Jobs to be done
- Language guidance
- Selection dimensions
- Disambiguation policy
- Niche boundaries
- Operator notes, which are admin-only by default

The compiled LLM layer remains Spanish Markdown. Tenant expertise should not
repeat global final-answer, planner, compaction, RAG, memory, or recall
contracts. Keep exact product names, SKUs, prices, stock, brands, compatibility
facts, and volatile policy facts in catalog/RAG/live-facts layers.

For a bounded hardware QA pass, run one discovery case, one
compatibility/missing-detail case, and one typo-heavy or regional-language case
when provider budget allows. Record pass/fail, aggregate token cost, source-token
counts, grounding/card alignment, and whether the answer stayed read-only.
Do not paste full customer text or assistant text in the runbook.

`planned_tool_answer` is one shopper-visible widget turn. Internally it can create a
planner provider request, a deterministic server-tools step, and a final-answer
provider request. In admin audit, verify the visible turn count separately from
provider request count; two provider requests for one visible user message is
expected for the planned workflow.

For widget runtime QA after Phase 28:

1. Ask through the real storefront widget, not a direct assistant call.
2. Confirm the answer creates one `chat_turn_*` row with `planner -> tool -> answer`
   workflow steps when tools are needed.
3. Confirm recommended product cards do not show broken image icons. Product
   media must load from active tenant origins or fall back to the designed
   placeholder.
4. Open a recommended product in a new tab and confirm the existing chat restores
   without briefly showing the empty welcome/prompts state.
5. Run the Phase 28 Sprint 5 Playwright smoke with a known restored session id
   when available:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"
BASE_URL=http://82.39.186.26:34159 \
PLATFORM_URL=http://82.39.186.26:34160 \
TENANT_PUBLIC_ID=ten_g6PuNsp2Cjaz4cpT \
RESTORE_SESSION_ID=chat_sess_... \
npm test -- --project=chromium
```

The optional restored-session smoke should fail on widget iframe CSP image
violations, native broken card images, or empty-chat restore flicker.

If a live widget turn fails with provider HTTP `429`, treat it as temporary
assistant/provider saturation in audit, not as proof that the shopper exceeded
the local widget message limit. Confirm the visible turn, workflow phase,
provider, model, HTTP status, and retry classification without copying prompts,
customer text, provider payloads, keys, or tokens. The public widget UX should
use `assistant_rate_limited` copy, expose only bounded retry metadata, and gate
the retry button until the server-provided or fallback cooldown expires.

For context-smoke recall QA, execute only when the remaining provider budget is
acceptable:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --context-smoke \
  --execute
```

Open the generated session in admin and confirm:

- The session transcript label is `Stored sanitized transcript`.
- Only the last `5` turns appear on the session page.
- Topic-aware memory shows active intent, prior topics, durable facts, and
  unresolved questions.
- Turn audit contains exact safe planner/final manifests.
- Manifest source tokens separate planner recent turns, memory, grounding,
  summary, and any QA-only recall layer.

Recall is intentionally enabled only inside this smoke path; normal tenant
traffic keeps bounded older-context recall disabled until Phase 26 decides
whether the measured quality gain justifies enabling it broadly.

## Phase 30 Corpus Evaluation QA

Phase 30 uses the deployed staging platform as the source of truth for manual QA
signals. The evaluator may review the latest staging chat sessions and create
new staging sessions, but reports must keep only safe session/turn/trace IDs,
aggregate runtime/catalog metadata, failure labels, and bounded redacted
summaries. Do not copy full customer text, assistant text, prompts, provider
payloads, tokens, or credentials into reports or docs.

Dry-run the paired corpus before spending provider requests:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --corpus general_store_baseline_v1 \
  --corpus hardware_store_niche_probe_v1
```

The dry-run prints the active staging tenant baseline: workflow contract, route
order, expertise profile hash, active product count, latest safe session IDs,
planned cases, and maximum provider requests. The paired corpora intentionally
use the same active staging tenant setup:

- `general_store_baseline_v1`: current general-store behavior.
- `hardware_store_niche_probe_v1`: hardware/tool niche probe using the same
  catalog and runtime path.

If a hardware/tool case has no matching catalog evidence, the expected quality
behavior is an honest no-match or safe related alternative. Do not count an
honest refusal as a model failure just because the niche prompt mentions
hardware.

Run live only when quota is reserved. Cerebras is limited to `5 RPM`, so keep
the evaluator `--rpm-limit 5` or lower and avoid parallel live runs:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --rpm-limit 5 \
  --corpus general_store_baseline_v1 \
  --corpus hardware_store_niche_probe_v1 \
  --execute
```

The live report is written under `tmp/assistant_evaluation/` by default. Review
failure labels first:

- `invented_product`
- `identifier_leakage`
- `price_comparison_missing`
- `price_comparison_wrong_order`
- `catalog_fit_absent`
- `card_text_mismatch`
- runtime labels such as provider or widget runtime issues

The report also records prompt-context review flags such as
`two_step_context_cost` so Phase 31 can decide whether the planner is adding
useful value, redundant context, or unnecessary two-step provider cost compared
with a direct-answer baseline.

Latest known Phase 30 live staging baseline, captured on 2026-05-21:

- Report path in the staging container:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T022034Z-ten_g6PuNsp2Cjaz4cpT.json`
- Workflow and route: `planned_tool_answer`, `cerebras/gpt-oss-120b`.
- Completed cases: 6.
- Runtime failed cases: 0.
- Failure labels: `price_comparison_missing` in 2 cases.
- Identifier leakage and product-existence accuracy passed in all measured
  cases.

For Phase 31, use the Phase 30 corpus runner for answer-quality parity with the
widget backend path and staging manual/browser smoke for iframe rendering parity.
Long-chat QA should be human-realistic e-commerce service dialogue with changing
but coherent constraints, not repeated filler text. Compare `planned_tool_answer` and
`direct_answer` only with a dry-run budget first, then a capped live run that
respects the Cerebras `5 RPM` limit.

The staging Spree store is a general store. Phase 31 profile QA should therefore
run the general-store profile as the baseline, optionally switch temporarily to
`Ferreteria y herramientas` for a niche-stress pass against the same catalog, and
then restore the tenant to the general-store profile before handoff. Record the
profile label/hash in each report so hallucination findings are attributable to
the profile used for that run.

Dry-run the Phase 31 long-chat workflow comparison before spending provider
requests:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --rpm-limit 5 \
  --corpus general_store_long_chat_service_v1 \
  --workflow-contracts direct_answer,planned_tool_answer
```

Run live only when the dry-run budget fits the daily cap and no other Cerebras
QA is running:

```bash
mix assistant.evaluate \
  --tenant-public-id ten_... \
  --origin http://82.39.186.26:34159 \
  --daily-attempt-limit 80 \
  --rpm-limit 5 \
  --corpus general_store_long_chat_service_v1 \
  --workflow-contracts direct_answer,planned_tool_answer \
  --execute
```

The long-chat corpus uses purpose-written ecommerce service context and a
bounded forced compaction check. Reports should be reviewed for
`compaction_continuity_missing`, `price_comparison_missing`,
`price_comparison_wrong_order`, identifier cleanup issues, runtime failures, and
provider request counts.

Latest Phase 31 staging notes from 2026-05-21:

- Dry-run: 2 cases, max 8 provider requests, profile `Tienda general`, 126
  active products, route `cerebras/gpt-oss-120b`.
- Live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T124525Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Direct workflow completed with local compaction continuity and no identifier
  leakage. Sparse phone-accessory evidence should be treated as a truthful
  limitation when the answer clearly says comparison is not possible.
- Planned workflow hit provider runtime/rate-limit failure during repeated
  Cerebras QA. Wait for the Cerebras window to cool down before rerunning route
  comparisons.
- Staging tenant profile was restored to `Tienda general`.

## Phase 48 AgentMemory Staging QA Notes

Latest Phase 48 Sprint 13 staging notes from 2026-06-04:

- Deployed staging commit:
  `ccf7153551b67b931bea6350635e6d8eab1d4197`.
- Tenant/origin: `ten_g6PuNsp2Cjaz4cpT`,
  `http://82.39.186.26:34159`.
- Schema state: AgentMemory tables are present; old chat memory tables are
  absent after the removal migration.
- Tenant readiness: tenant and storefront origin are active; assistant profile
  is enabled; semantic RAG is ready with 0 active local-hash, failed, or pending
  chunks.
- Corpus under test:
  `general_store_baseline_v1` plus `general_store_long_chat_service_v1`.
- OpenRouter QA route order:
  `openrouter/deepseek/deepseek-v4-flash`,
  `openrouter/minimax/minimax-m2.7`,
  `openrouter/openai/gpt-5.4-nano`,
  `openrouter/google/gemini-3.1-flash-lite`.
- Dry-run cap after deploy:
  `daily_attempt_limit=220`, `rpm_limit=30`, `token_budget=420000`,
  `prompt_budget_mode=8k`, `tenant_route_limit=4`,
  `max_provider_requests=136`, `current_daily_openrouter_attempts=20`, and
  `remaining_daily_attempts_after_max=64`.
- Live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260604T192919Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Result: 5 completed cases, 0 runtime failed cases. Remaining quality labels:
  `price_comparison_missing` in 3 cases. Identifier leakage passed in all
  measured cases.
- Runtime defect found and fixed during Sprint 13: phase-level OpenRouter
  structured-output validation now falls through to the next ordered tenant route
  after the primary route retry also fails. The pre-fix failure report was
  `/tmp/assistant_evaluation/assistant-evaluation-20260604T190750Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Public storefront/widget checks passed:
  `bin/agentic-assistant-platform-widget-smoke` reported script/config `PASS`; a
  widget-authenticated HTTP session `chat_sess_Jc8T17bJ7quR_CoYyT9JILu2`
  returned 3/3 message posts with `201`, preserved the plumbing follow-up
  context, and preserved the read-only contract. Do not record the widget token
  or raw messages in handoffs.

## Phase 49 Unified Attempt Runtime Staging QA Notes

Latest Phase 49 Sprint 7 staging notes from 2026-06-05:

- Deployed staging commit:
  `ad3bce646ac27533c81f7eb146c3fd894db307d5`.
- Tenant/origin: `ten_g6PuNsp2Cjaz4cpT`,
  `http://82.39.186.26:34159`.
- Health and migrations: `/up` returned healthy and release migrations reported
  `Migrations already up`.
- Deployment note: direct-port staging still requires stopping the running app
  before deploy because `proxy: false` publishes `34160:4000`.
- Sprint 7 defect found and fixed: safe assistant evaluation reports were not
  serializing per-case route diagnostics. Commit
  `ad3bce646ac27533c81f7eb146c3fd894db307d5` includes the fix and focused test
  coverage.
- Initial 2-route live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T111446Z-ten_g6PuNsp2Cjaz4cpT.json`.
  It failed safely after 3 cases because both selected tenant routes timed out
  for one case. The report contained ordered-route fallback counters and exposed
  no app serialization defect after the fix.
- Final dry-run cap after redeploy:
  `daily_attempt_limit=220`, `rpm_limit=30`, `token_budget=420000`,
  `tenant_route_limit=4`, `max_provider_requests=136`,
  `current_daily_openrouter_attempts=19`, and
  `remaining_daily_attempts_after_max=65`.
- Final live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T112150Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Result: 5 completed cases, 0 failed cases, 15 total chat attempts, 14
  succeeded attempts, 1 timeout handled by ordered-route fallback, 13 strict
  response-format attempts, 2 tool-call attempts, and 0 contract failures.
  Remaining quality label: `price_comparison_missing` in 1 case.
- Route diagnostics are present per case. Final aggregate routes showed
  `openrouter/deepseek/deepseek-v4-flash` for 14 attempts and
  `openrouter/minimax/minimax-m2.7` for 1 fallback attempt.
- Latest-session AgentMemory diagnostics were present in the report; sessions
  with memory work showed 4 AgentMemory attempts, 2 strict response-format
  memory attempts, 2 deterministic local memory attempts, and 0 failed memory
  attempts.
- Report safety scan was clean for OpenRouter key literals, bearer-token
  patterns, AgenticAssistantPlatformVe token patterns, authorization keys, raw provider keys
  or bodies, raw response keys, and hidden reasoning keys.

Latest Phase 49 Sprint 8 staging notes from 2026-06-05:

- Deployed staging commit:
  `ba135b9704403ba01f58f3e4f87f868885897e81`.
- Audit artifact merged into archived plan:
  `docs/archive/phase-49-unified-llm-attempt-runtime-plan.md`.
- Required audit fix: chat and AgentMemory attempt metadata now redacts
  token-like values under otherwise safe metadata keys, drops hidden-reasoning
  keys, truncates metadata keys and string values, and bounds metadata lists.
- Local validation before deploy: Phase 49 focused test slice passed 90 tests;
  `mix precommit` passed 802 tests.
- Health and migrations after deploy: `/up` returned healthy and release
  migrations reported `Migrations already up`.
- Final dry-run cap after deploy:
  `daily_attempt_limit=220`, `rpm_limit=30`, `token_budget=420000`,
  `tenant_route_limit=4`, `max_provider_requests=136`,
  `current_daily_openrouter_attempts=34`, and
  `remaining_daily_attempts_after_max=50`.
- Final live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T114920Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Result: 5 completed cases, 0 failed cases, 22 total chat attempts, 17
  succeeded attempts, 5 failed attempts recovered by retry/fallback, 3
  same-route structured contract retries, 2 ordered-route fallbacks, 18 strict
  response-format attempts, 4 tool-call attempts, and 0 mixed-contract attempts.
  Remaining quality label: `price_comparison_missing` in 2 cases.
- Contract failures observed and recovered during the successful run:
  `answer_text_required` 3 times and `invalid_json` 1 time.
- Route diagnostics are present per case. Final aggregate routes showed
  `openrouter/deepseek/deepseek-v4-flash` for 20 attempts and
  `openrouter/minimax/minimax-m2.7` for 2 fallback attempts.
- Latest-session AgentMemory diagnostics were present in the report; sessions
  with memory work showed 4 AgentMemory attempts, 2 strict response-format
  memory attempts, 2 deterministic local memory attempts, and 0 failed memory
  attempts.
- Report safety scan was clean for OpenRouter key literals, bearer-token
  patterns, AgenticAssistantPlatformVe token patterns, authorization keys, raw provider keys
  or bodies, raw response keys, and hidden reasoning keys.

## Files

- `Dockerfile`: Phoenix release image with Tailwind/npm asset build.
- `config/deploy.yml`: Kamal app, registry, direct-port staging, env, and Postgres accessory config.
- `config/deploy.staging.yml`: destination marker for `kamal ... -d staging`.
- `.kamal/secrets.staging.example`: copy to `.kamal/secrets.staging`.
- `.envrc.example`: minimal `direnv` loader example.
- `.env.staging.example`: staging deployment environment example.
- `.env.production.example`: future production environment example.

## Local Environment

Load the local deployment variables through `direnv`:

```bash
direnv allow
```

Keep target environments separate. The recommended pattern is:

- Keep `.envrc` untracked as the active loader.
- Keep staging values in an ignored `.env.staging`.
- Keep future production values in an ignored `.env.production`.
- Source exactly one target from `.envrc`:

```bash
source_env .env.staging
```

Do not load staging and production values in the same shell. Production must use
its own `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, database credentials, provider
keys, e-commerce credentials, host, scheme, and deploy service identity. The
current Phase 14 deployment is staging-only; production should get its own
Kamal destination/config and `.kamal/secrets.production` file later.

To initialize from examples:

```bash
cp .envrc.example .envrc
cp .env.staging.example .env.staging
direnv allow
```

Verify variable presence without printing secrets:

```bash
for v in \
  KAMAL_SERVICE \
  KAMAL_IMAGE \
  KAMAL_REGISTRY_SERVER \
  KAMAL_REGISTRY_USERNAME \
  KAMAL_REGISTRY_PASSWORD \
  KAMAL_HOST \
  KAMAL_SSH_USER \
  KAMAL_SSH_PORT \
  KAMAL_HTTP_PORT \
  SECRET_KEY_BASE \
  TOKEN_DIGEST_SECRET \
  AGENTIC_ASSISTANT_PLATFORM_DATABASE_PASSWORD \
  OPENROUTER_VALIDATION_TENANT_PUBLIC_ID
do
  if [ -n "${!v:-}" ]; then echo "$v=set"; else echo "$v=missing"; fi
done
```

Expected non-secret staging values:

```bash
export KAMAL_SERVICE=agentic_assistant_platform_ve_staging
export KAMAL_IMAGE=loldlm1/agentic_assistant_platform_ve
export KAMAL_REGISTRY_SERVER=ghcr.io
export KAMAL_HOST=82.39.186.26
export KAMAL_SSH_USER=admin
export KAMAL_SSH_PORT=22
export KAMAL_HTTP_PORT=34160
export OPENROUTER_VALIDATION_TENANT_PUBLIC_ID=ten_replace_with_staging_tenant_public_id
```

Generate missing staging secrets locally and store them only in `.envrc` or a
secret manager:

```bash
mix phx.gen.secret
openssl rand -base64 32
```

Use the first value as `SECRET_KEY_BASE` and the second value as
`AGENTIC_ASSISTANT_PLATFORM_DATABASE_PASSWORD`. Keep the existing `TOKEN_DIGEST_SECRET` stable
because token digests depend on it.

## Kamal Secrets

Copy the example file:

```bash
cp .kamal/secrets.staging.example .kamal/secrets.staging
```

Do not commit `.kamal/secrets.staging`.

The file references local environment variables. It should not contain raw
literal secrets unless you intentionally keep it untracked and private.

For production later, use a separate ignored file:

```bash
.kamal/secrets.production
```

Do not reuse `.kamal/secrets.staging` for production.

## Preflight

Confirm local tooling:

```bash
kamal version
docker version
ssh admin@82.39.186.26 'id && docker ps --format "{{.Names}}\t{{.Ports}}"'
```

Confirm the target port is still free:

```bash
ssh admin@82.39.186.26 'ss -H -tuln | awk "{print \$5}" | grep -E ":(34160)$" || true'
```

The command should print nothing. If it prints a listener, choose another high
port and update `KAMAL_HTTP_PORT`.

## Build And Local Smoke

Build the staging image locally with SSL redirects disabled:

```bash
docker build --build-arg PHX_FORCE_SSL=false -t agentic_assistant_platform_ve:staging-local .
```

The Dockerfile sets `XDG_CACHE_HOME=/app/.cache` so Bumblebee/EXLA can cache
model artifacts in a writable directory at runtime.

## Container Resource Plan

The current VPS staging host is shared with the Spree staging stack:

- CPU: 3 vCPU.
- Memory: 7.7 GiB total with swap enabled.
- Disk: 49 GiB root volume, currently tight and should be monitored before image-heavy deploys.

Phase 14 does not set hard Docker CPU or memory limits. The app and Postgres
containers share host resources with the existing Spree containers. The
conservative staging runtime controls are:

- `agentic_assistant_platform_ve_staging` web container: one Phoenix node, `POOL_SIZE=5`,
  fake LLM by default, local embeddings enabled for QA.
- `agentic-assistant-platform-ve-staging-postgres`: one `pgvector/pgvector:pg16` accessory
  container with a dedicated Docker volume.
- Existing Spree staging containers remain on the same VPS and are not modified
  by this deployment.

Expected staging resource budget:

- Platform web/release: target under 1.5-2.5 GiB RAM during normal smoke QA, with
  short spikes possible on first Bumblebee/EXLA model load.
- Platform Postgres accessory: target under 512 MiB-1 GiB for staging catalog/RAG QA.
- Host reserve: leave capacity for Spree, Docker, SSH, OS services, and swap.

Production should not blindly reuse this shared raw-port staging budget. The
production phase should choose either a dedicated VPS or explicit Docker
resource limits after expected traffic, OpenRouter mode, Oban queue volume,
embedding strategy, and database placement are known.

## First Deploy

Boot the Postgres accessory and deploy the app:

```bash
kamal setup -d staging
```

If setup fails after the accessory is already created, retry with:

```bash
kamal accessory boot postgres -d staging
kamal deploy -d staging
```

This staging config disables Kamal proxy and publishes the app container
directly as `34160:4000`. That avoids changing the existing Spree proxy on
`34159`, but future redeploys may have short downtime because Docker cannot
bind the same host port for two app containers at once.

For subsequent raw-port deploys after the first healthy web container exists,
use a short staging-only maintenance window:

```bash
kamal app stop -d staging
kamal deploy -d staging
```

On a brand-new database, the first web boot may restart until migrations create
the Oban tables. If that happens during `kamal setup`, run the migration command
from another shell, then let `kamal setup` continue or retry `kamal deploy`.

## Migrations

Run migrations after the first successful deploy:

```bash
kamal app exec -d staging -p --reuse "bin/migrate"
```

This staging config publishes the app directly on `34160:4000`, so one-off
`kamal app exec` containers would try to bind the same port and fail. Use
`--reuse` for release commands that can safely run inside the active web
container.

Check app health:

```bash
curl -fsS http://82.39.186.26:34160/up
```

## Operator Bootstrap

Create or update the first internal operator through a one-off container that
does not publish the app port:

```bash
tmp_env="$(mktemp)"
chmod 600 "$tmp_env"
printf 'ADMIN_EMAIL=%s\n' "$ADMIN_EMAIL" >> "$tmp_env"
printf 'ADMIN_PASSWORD=%s\n' "$ADMIN_PASSWORD" >> "$tmp_env"

remote_tmp="$(ssh admin@82.39.186.26 'mktemp')"
scp "$tmp_env" "admin@82.39.186.26:$remote_tmp"
rm -f "$tmp_env"

ssh admin@82.39.186.26 "
  chmod 600 '$remote_tmp'
  image=\$(docker ps \
    --filter label=service=agentic_assistant_platform_ve_staging \
    --filter label=role=web \
    --format '{{.Image}}' | head -1)
  docker run --rm \
    --network kamal \
    --env PORT=4000 \
    --env PHX_HOST=82.39.186.26 \
    --env PHX_SCHEME=http \
    --env PHX_URL_PORT=34160 \
    --env-file .kamal/apps/agentic_assistant_platform_ve_staging-staging/env/roles/web.env \
    --env-file '$remote_tmp' \
    \"\$image\" \
    bin/agentic_assistant_platform_ve eval 'AgenticAssistantPlatformVe.Release.create_operator_from_env()'
  status=\$?
  rm -f '$remote_tmp'
  exit \$status
"
```

Before running this, provide `ADMIN_EMAIL` and `ADMIN_PASSWORD` through a safe
shell environment. Operators are always created or updated as owners;
`ADMIN_ROLE` is rejected. Do not persist the admin password in Kamal app secrets;
pass it only for this one release eval command.

Do not use `kamal app exec --reuse` for this operator bootstrap until the
release helper is changed to avoid starting the full Phoenix endpoint. The
current helper starts the app, so running it inside the active web container
would conflict with port `4000`.

## Tenant And Integration Setup

In `/admin`:

1. Create a tenant for the staging e-commerce app.
2. Add exact origin `http://82.39.186.26:34159`.
3. Create a widget token and copy the raw value only once.
4. Create the read-only integration token in the source e-commerce admin.
5. Configure the e-commerce connection to the staging store API and paste the source-owned bearer token once. The platform stores it encrypted and never renders it again.
6. Set the connection source reference to the stable e-commerce store ID, for example `spree-main-ve`.
7. Create a platform integration API key scoped to `integration:catalog:events` if the e-commerce backend will send webhook callbacks.
8. Run catalog sync.
9. Run RAG product chunk indexing.
10. Install the generated widget snippet into the staging e-commerce app.

`AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY` is required for staging releases so encrypted
connection credentials can be decrypted after deploy/restart. Generate a
staging-only value with:

```bash
mix run -e 'IO.puts(32 |> :crypto.strong_rand_bytes() |> Base.encode64())'
```

Keep staging and future production values separate. `SPREE_STORE_TOKEN` remains
only as an explicit external-provider fallback for integrations that cannot yet
create source-owned tokens through their own admin.

## Phase 56 Rails-Backed Staging Setup

Phase 56 adds an explicit staging helper for the Rails-backed Spree Store VE
tenant used by RAG/search consolidation. The default platform seed remains
model-catalog-only; this helper is run only when an operator intentionally
prepares or verifies the Spree Store VE staging fixture.

The helper creates or updates:

- one active tenant for Spree Store VE staging,
- an allowed tenant origin for `http://82.39.186.26:34159`,
- enabled tenant widget settings,
- one active `spree_store_ve` e-commerce connection with
  `source_store_id=tienda_demo_1`,
- a runtime-env credential fallback pointing at `SPREE_STORE_TOKEN`.

Run the setup without generating raw widget or integration tokens:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase56_staging_setup(origin: \"http://82.39.186.26:34159\") |> AgenticAssistantPlatformVe.Seeds.print_phase56_staging_summary()'"
```

The command is idempotent for the tenant, origin, widget settings, and
connection. It prints only public IDs, safe connection labels, credential source
status, product counts, and token status. It does not print raw tokens by
default.

Generate one-time tenant widget or platform integration tokens only when a QA
operator is ready to install them:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase56_staging_setup(origin: \"http://82.39.186.26:34159\", reveal_widget_token: true) |> AgenticAssistantPlatformVe.Seeds.print_phase56_staging_summary()'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase56_staging_setup(origin: \"http://82.39.186.26:34159\", reveal_integration_token: true) |> AgenticAssistantPlatformVe.Seeds.print_phase56_staging_summary()'"
```

The reveal commands print the raw `aapv_wgt_*` or `aapv_int_*` token exactly
for that handoff. Do not paste raw tokens into docs, shell history shared with
other operators, Kamal secrets, app logs, screenshots, traces, or committed QA
artifacts. If a token is lost, rerun the explicit reveal command to create a new
token and revoke stale keys from the owner admin when practical.

For local development, the same helper can be run through Mix:

```bash
mix agentic_assistant_platform_ve.phase56.staging_setup \
  --origin http://82.39.186.26:34159 \
  --public-storefront-base-url http://82.39.186.26:34161/ve/es
mix agentic_assistant_platform_ve.phase56.staging_setup --origin http://82.39.186.26:34159 --reveal-widget-token
mix agentic_assistant_platform_ve.phase56.staging_setup --origin http://82.39.186.26:34159 --reveal-integration-token
```

After setup, use the existing read-only contract smoke and catalog/RAG admin
checks. Phoenix catalog products are derived search/RAG projections of Rails
data. Rails remains the source of truth for product admin, prices, stock, carts,
checkout, payment proof, fiscal documents, and media management.

## Phase 54 Organization Widget Setup

Phase 54 adds an explicit staging helper for the organization widget release
candidate. The default platform seed remains model-catalog-only; this helper is
run only when an operator intentionally prepares the Phase 54 QA fixture.

The helper creates or updates:

- one active organization,
- two active tenant stores,
- tenant and organization origins for `http://82.39.186.26:34159`,
- organization memberships,
- the default organization catalog assistant,
- the assistant knowledge scope for both tenants,
- enabled organization widget settings,
- synthetic active catalog documents for deterministic organization RAG QA.

Run the setup without generating a raw widget token:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase54_staging_setup(origin: \"http://82.39.186.26:34159\") |> AgenticAssistantPlatformVe.Seeds.print_phase54_staging_summary()'"
```

The command is idempotent for the organization, tenants, origins,
memberships, knowledge scope, widget settings, connections, and synthetic
catalog records. It prints only public IDs, counts, source-store labels, and
token status.

Generate a one-time organization widget token only when a QA operator is ready
to install or run the organization widget smoke:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Seeds.phase54_staging_setup(origin: \"http://82.39.186.26:34159\", reveal_widget_token?: true) |> AgenticAssistantPlatformVe.Seeds.print_phase54_staging_summary()'"
```

The second command prints the raw `aap_org_wgt_*` token exactly for that
handoff. Do not paste it into docs, shell history shared with other operators,
Kamal secrets, app logs, screenshots, traces, or committed QA artifacts. If the
token is lost, rerun the explicit reveal command to create a new token and
revoke stale keys from the owner admin when practical.

For local development, the same helper can be run through Mix:

```bash
mix agentic_assistant_platform_ve.phase54.staging_setup --origin http://82.39.186.26:34159
mix agentic_assistant_platform_ve.phase54.staging_setup --origin http://82.39.186.26:34159 --reveal-token
```

Sprint 14 staging closeout on 2026-06-15 used organization
`org_gmigpZRsXWS8Y6MM` with two tenant stores and four synthetic active catalog
documents. Safe validation evidence:

- A final committed image was deployed to staging and reported healthy.
- `/up` returned `{"status":"ok","app":"agentic_assistant_platform_ve"}`.
- `bin/migrate` reported migrations already up after deploy.
- Allowed organization widget preflight from `http://82.39.186.26:34159`
  returned `204`.
- Disallowed organization widget origin was blocked with a safe auth failure.
- A real OpenRouter organization runtime turn completed for session
  `chat_sess_z4xZJjciXSAx5rK-LxY4BCq-` and turn
  `chat_turn_poVD4B7kqggEKHjdVrBTXa9-`, with successful planner and final
  answer attempts on `google/gemini-3.1-flash-lite-20260507`.
- The public organization widget session API returned one completed turn, two
  messages, four public citations, and safe store labels for both Phase 54 QA
  stores.
- Chromium tenant widget shell smoke passed.
- Chromium organization widget browser smoke from the e-commerce origin passed:
  config `200`, session `201`, turn stream `200`, and product cards rendered.

Do not paste the raw organization widget token, synthetic message text,
provider request/response bodies, hidden reasoning, prompt payloads, or full
transcripts into this runbook. Record only public IDs, status codes, safe store
labels, attempt counts, provider/model labels, and aggregate citation counts.

## Webhook Smoke

After creating a platform integration API key with `integration:catalog:events`, send
a compact product signal from a safe shell. Do not paste the raw token into logs
or committed files.

```bash
export PLATFORM_INTEGRATION_TOKEN='aapv_int_one_time_revealed_token'
export IDEMPOTENCY_KEY="staging-product-updated-$(date +%s)"

curl -fsS \
  -H "Authorization: Bearer $PLATFORM_INTEGRATION_TOKEN" \
  -H "X-Idempotency-Key: $IDEMPOTENCY_KEY" \
  -H "X-Agentic-Assistant-Platform-Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -H "Content-Type: application/json" \
  -d '{
    "event_type": "catalog.product_updated",
    "source": "spree_store_ve",
    "source_store_id": "spree-main-ve",
    "external_id": "prod_123",
    "occurred_at": "2026-05-11T13:00:00Z",
    "metadata": {"reason": "staging_smoke"}
  }' \
  http://82.39.186.26:34160/api/v1/integrations/catalog/product-updated
```

Repeat the same request with the same idempotency key to confirm the response
returns `"duplicate": true` and does not enqueue duplicate work.

## Browser QA

After this staging deployment is healthy, use staging as the default browser QA
target. The local environment is intentionally no longer the routine browser QA
target because full local app runs are slow on the current machine. Keep local
commands for narrow checks only: docs review, formatting, compile/test checks
for code changes, Kamal config validation, Docker build validation, or focused
debugging that cannot be isolated on staging.

For general Platform app smoke checks that are not specific to the storefront widget,
you can still generate a temporary harness outside the repo:

```bash
bash /home/loldlm/.codex/skills/token-efficient-web-qa/scripts/qa-bootstrap.sh \
  --dir /tmp/agentic_assistant_platform_ve-web-qa \
  --url http://82.39.186.26:34160 \
  --package-manager npm

cd /tmp/agentic_assistant_platform_ve-web-qa
npm install
npx playwright install chromium
```

Run compact smoke checks:

```bash
bash /home/loldlm/.codex/skills/token-efficient-web-qa/scripts/qa-run.sh \
  --dir /tmp/agentic_assistant_platform_ve-web-qa \
  --url http://82.39.186.26:34160 \
  --browsers chromium
```

For the e-commerce embed path, prefer the committed Phase 17 harness:

```bash
cd "${PLATFORM_REPO:?set Phoenix project checkout}/.qa/web"
npm ci
npx playwright install chromium
BASE_URL=http://82.39.186.26:34159 npm test -- --project=chromium
```

Report only pass/fail counts, failed test names, first useful error line, and
artifact paths. If the committed harness fails before the new Platform image is
deployed, the expected first failure is the old 268px closed launcher width.

## Logs And Status

```bash
kamal details -d staging
kamal app logs -d staging
kamal accessory logs postgres -d staging
```

Review logs for boot failures, migration errors, Oban startup, Bumblebee model
load failures, and token/secret leakage. Logs must not contain raw customer
messages, provider prompts, provider keys, widget tokens, integration tokens,
admin tokens, or session tokens.

For cross-stack observability acceptance, let the Rails repo orchestrate the
debug bundle after Phoenix staging is deployed:

```bash
cd /home/loldlm/rails_projects/spree_store_ve
export DEBUG_SESSION_ID=dbg_YYYYMMDD_observability_links
export DEBUG_BUNDLE_DIR=/home/loldlm/rails_projects/spree_store_ve/tmp/debug/$DEBUG_SESSION_ID
DEBUG_SESSION_ID=$DEBUG_SESSION_ID \
DEBUG_BUNDLE_DIR=$DEBUG_BUNDLE_DIR \
DEBUG_FLOW_NAME=observability-link-smoke \
bin/capture-debug-bundle --since 15m --lines 300
```

The Phoenix evidence should be bounded in `phoenix.log` and correlated by
`debug_session_id`. Production capture is approval-only and must not include raw
customer messages, prompts, transcripts, provider payloads, tokens, or cookies.

## Semantic RAG Gate

Before spending live OpenRouter requests, verify the staging tenant has semantic
RAG health. This is especially important when the catalog was synced while the
embedding provider was still `local:hash-v1`.

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(Application.get_env(:agentic_assistant_platform_ve, :rag) |> Keyword.take([:embedding_provider, :embedding_model, :embedding_dimensions]))'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.RAG.Embeddings.Health.runtime_summary())'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); {:ok, scope} = AgenticAssistantPlatformVe.Tenants.fetch_scope_by_public_id(\"ten_...\"); IO.inspect(AgenticAssistantPlatformVe.RAG.Embeddings.Health.tenant_index_summary(scope) |> Map.take([:active_local_hash_chunks, :active_pending_chunks, :active_failed_chunks, :semantic_ready]))'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); Mix.Tasks.Rag.SemanticGate.run([\"--tenant-public-id\", \"ten_...\"])'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); Mix.Tasks.Rag.ReindexChunks.run([\"--tenant-public-id\", \"ten_...\", \"--dry-run\", \"--limit\", \"250\"])'"
```

The output must not contain product payloads, prompts, customer messages,
tokens, or credentials. `rag.semantic_gate` should report `serving_state`,
`active_product_count`, `active_products_with_chunks`,
`active_products_missing_chunks`, active local-hash/pending/failed chunk counts,
and `readiness_reason`. If Bumblebee is expected and the gate reports
`serving_not_running`, `active_products_missing_chunks`,
`active_local_hash_chunks`, `active_pending_chunks`, or
`active_failed_chunks`, reindex the tenant from the admin RAG page or a safe
`rag.reindex_chunks` command before live LLM QA.

## Capped Live LLM QA

Routine staging widget smoke should keep using fake/demo responses. Real
OpenRouter QA is opt-in and capped so the Free-model daily request budget is not
spent accidentally.

Dry-run the planned smoke:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.LiveLlmSmoke.dry_run(\"ten_...\", \"http://82.39.186.26:34159\"))'"
```

Run the live smoke only when the semantic RAG gate passes and the operator has
confirmed current OpenRouter Free-model quota:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.LiveLlmSmoke.run(\"ten_...\", \"http://82.39.186.26:34159\", model: \"nvidia/nemotron-nano-9b-v2:free\", attempt_limit: 1, daily_attempt_limit: 6))'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.LiveLlmSmoke.run(\"ten_...\", \"http://82.39.186.26:34159\", model: \"openai/gpt-oss-20b:free\", attempt_limit: 1, daily_attempt_limit: 6))'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.LiveLlmSmoke.run(\"ten_...\", \"http://82.39.186.26:34159\", model: \"google/gemma-4-26b-a4b-it:free\", attempt_limit: 1, daily_attempt_limit: 6))'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.LiveLlmSmoke.run(\"ten_...\", \"http://82.39.186.26:34159\", model: \"openai/gpt-oss-120b:free\", attempt_limit: 1, daily_attempt_limit: 6))'"
```

The default cap is 3 automated OpenRouter attempts per tenant/day. Use
`attempt_limit: 1` for a targeted one-model probe because Free endpoints can
return transient `429` responses when several requests are sent back-to-back.
Increase `daily_attempt_limit` only when the operator has confirmed available
quota and wants to compare several models or run the fuller three-prompt smoke.
Staging runtime constrains `OPENROUTER_MODELS` to the Free model IDs and sets
`OPENROUTER_MAX_PROMPT_PRICE=0.0` plus `OPENROUTER_MAX_COMPLETION_PRICE=0.0`.
Configure staging with `LLM_LIVE_QA_ENABLED=true` and optionally
`LLM_LIVE_QA_DAILY_ATTEMPT_LIMIT=3` when live QA is intentionally enabled.
Stop on the first provider auth, quota, timeout, or configuration failure.

## Manual Widget Live LLM QA

The storefront widget stays on fake/demo responses until an operator changes the
tenant widget settings in Platform admin. Use live widget mode only after the
semantic RAG gate is green and current OpenRouter Free-model quota has been
confirmed.

For the current paid OpenRouter production path, set **Assistant mode** to live
routes and configure the **Ordered LLM routes** list directly. Do not configure
OpenRouter fallback-model settings; Phase 45 removed those legacy fields from
runtime and the database. The current deployed staging route order is
`openrouter/deepseek/deepseek-v4-flash`,
`openrouter/minimax/minimax-m2.7`,
`openrouter/google/gemini-3.1-flash-lite`, then
`openrouter/openai/gpt-oss-120b`. Keep direct Cerebras only for parity QA
sessions.

To run a manual staging widget QA pass:

1. Open Platform admin for tenant `ten_g6PuNsp2Cjaz4cpT`.
2. In **LLM routing**, set **Response mode** to live routes.
3. Set **Ordered LLM routes** to the current measured route order, one route per
   line.
4. Set **Daily live cap** to the number of attempts reserved for the manual QA
   window.
5. Use the Spree staging widget at `http://82.39.186.26:34159` and ask one
   short product question.
6. Verify the answer is helpful, grounded in catalog context, and read-only. It
   must not claim to create carts, checkout, orders, product mutations, or
   support handoffs.
7. Review the safe strict-schema report for the new session to confirm strict
   request flags, Response Healing, and no hidden `model_fallback` candidates.
8. Return **Response mode** to demo only when the QA window should stop spending
   live provider quota.

Check the tenant OpenRouter attempt count without printing prompts or answers:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); {:ok, scope} = AgenticAssistantPlatformVe.Tenants.fetch_scope_by_public_id(\"ten_g6PuNsp2Cjaz4cpT\"); IO.inspect(%{daily_openrouter_attempts: AgenticAssistantPlatformVe.LLM.BudgetPolicy.daily_openrouter_attempts(scope)})'"
```

The public widget config endpoint intentionally does not expose `llm_mode`,
selected model, daily live cap, OpenRouter keys, provider payloads, prompts, or
retrieval trace internals. Those controls are server-side admin settings only.

## Phase 22 Chat Audit And Memory QA

Phase 22 makes the chat session the primary admin audit object. Use this after a
manual widget or automated live-evaluation run:

1. Open Platform admin for the tenant and go to **Activity**.
2. Use **Recent chats** as the primary entry point. A chat ID owns the child
   turn IDs, attempts, workflow steps, retrieval traces, and token totals.
3. Open a chat audit page and verify:
   - Redacted transcript is visible, but raw prompts, raw customer messages,
     hidden reasoning, tool arguments, and secrets are not visible.
   - Conversation memory shows bounded deterministic fields such as normalized
     intent, known constraints, products discussed, negative catalog findings,
     unresolved question, clarification count, and last recommendation summary.
   - Context budget separates active next-turn token estimates from cumulative
     provider spend.
   - Failure summary distinguishes receive timeout, provider `408`, rate limit,
     provider unavailable, client cancelled, and unknown provider failure.
   - Child turn links still open the Phase 21 turn audit for planner/tool/final
     diagnostics.

Repair deterministic memory for one retained redacted chat without spending LLM
tokens:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); {:ok, scope} = AgenticAssistantPlatformVe.Tenants.fetch_scope_by_public_id(\"ten_...\"); session = AgenticAssistantPlatformVe.Chat.get_session_by_public_id(scope, \"chat_sess_...\"); IO.inspect(AgenticAssistantPlatformVe.Chat.repair_session_memory(scope, session))'"
```

Dry-run the multi-turn evaluation harness before spending provider requests:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.dry_run(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

Execute only when Cerebras quota, RPM, and daily token budget are acceptable:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.run(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

## Phase 26 Product Memory And Tool-Chain QA

Phase 26 added active/prior anchored product memory and tool-chain diagnostics.
After Phase 44, the active planned path records planner, optional native
tool-orchestrator, after-tool planner, and final-answer state through
`WorkflowState`. The terminal answer attempt still uses structured JSON and
provider tools remain disabled outside the bounded native tool-orchestrator
phase.

Dry-run the bounded tool-stress smoke before spending provider requests:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.tool_smoke_dry_run(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

Execute only when Cerebras quota and the `5` RPM pacing window are acceptable:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.run_tool_smoke(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

After the run, open the chat session audit and verify:

- Conversation memory shows active and prior anchored product context using
  catalog identity, not invented visible titles.
- The tool workflow step exposes `search_products`, deterministic product
  context enrichment, and top `1-3` live-facts status when available.
- Final cards and answer text reference only validated selected product
  identities.

## Phase 27 Provider Reliability And Widget-Turn QA

Phase 27 moves reliability evaluation to the same durable widget-turn path used
by the storefront. The live QA runner is `widget_turn` only; old direct-response
checks are deprecated because they skip widget turn rows, restore polling, retry
state, workflow-step parity, and admin audit parity.

Dry-run before spending provider requests. Confirm the output shows
`runner: "widget_turn"`, the expected provider-request count, and an acceptable
minimum runtime for the configured provider pacing:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.tool_smoke_dry_run(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

Execute only when the tenant is intentionally configured for live QA and
Cerebras/OpenRouter provider quota is acceptable:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); IO.inspect(AgenticAssistantPlatformVe.Operations.AssistantEvaluation.run_tool_smoke(\"ten_...\", \"http://82.39.186.26:34159\", daily_attempt_limit: 80, prompt_budget_mode: \"8k\", rpm_limit: 5, token_budget: 420_000))'"
```

After the run, open the chat session audit and verify:

- Each evaluated prompt created a `chat_turn_*` row and linked attempts.
- Attempt rows show provider correlation fields such as provider body id,
  generation id or safe request-id-like header when the provider returned one.
- Timeout rows show `received=false`, Platform elapsed time, configured timeout, and
  the transport failure category.
- Planner and answer calls for Cerebras/OpenRouter show a non-zero provider
  pacing gap when calls would otherwise start too close together.
- Widget restore polling failures use `session_snapshot_rate_limited` copy and
  do not replace a provider failure with shopper-facing `Demasiados mensajes`.
- The answer does not imply cart, checkout, reservation, or purchase mutation.

## Usage, Retention, And Sentry

Usage rollups and retention jobs run through Oban cron. Operator repair commands
should stay tenant-scoped and compact:

```bash
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Usage.Workers.DailyRollupWorker.enqueue(%{\"date\" => Date.utc_today() |> Date.to_iso8601()})'"
kamal app exec -d staging --reuse "env -u PHX_SERVER bin/agentic_assistant_platform_ve eval 'Application.ensure_all_started(:agentic_assistant_platform_ve); AgenticAssistantPlatformVe.Chat.Workers.RetentionWorker.enqueue(%{\"dry_run\" => true})'"
```

Set `SENTRY_DSN` only after the scrubber is deployed. Sentry events pass through
`AgenticAssistantPlatformVe.Sentry.before_send/1` and request body scrubbing before being sent.
Do not enable Sentry with raw request bodies, authorization headers, cookies,
provider payloads, prompts, customer messages, widget tokens, integration
tokens, admin tokens, provider keys, or e-commerce credentials.

## Rollback

For code rollback:

```bash
kamal rollback <version> -d staging
```

If direct port publishing blocks a zero-downtime redeploy, use a short
staging-only maintenance window:

```bash
kamal app stop -d staging
kamal deploy -d staging
```

If the widget breaks the staging e-commerce page, remove the widget snippet
from the e-commerce app first, then debug the platform.

Database rollbacks must be considered separately from image rollbacks. Do not
run destructive migration rollback commands unless the target version and data
impact are understood.

## Known Staging Tradeoffs

- Raw HTTP `IP:PORT` staging disables Phoenix force SSL at image build time with `PHX_FORCE_SSL=false`.
- Direct port publishing is simpler than changing the existing Spree proxy, but redeploys can have short downtime.
- Local embeddings are enabled for QA and may make first boot slower while model artifacts download and compile.
- Fake LLM provider is the default, so this validates integration and retrieval flow before spending OpenRouter budget.
