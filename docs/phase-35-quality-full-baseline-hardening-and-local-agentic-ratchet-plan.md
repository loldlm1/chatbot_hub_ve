# Phase 35: Quality Full Baseline Hardening And Local Agentic Ratchet

**Generated**: 2026-05-23
**Estimated Complexity**: High
**Status**: Completed and deployed to staging

## Overview

Phase 34 made the chat runtime maintainable enough to stop treating broad
quality failures as background noise. Phase 35 turns the current report-first
`mix quality.full` baseline into an agent-friendly local quality gate without
weakening runtime behavior, tenant isolation, widget contracts, or provider
guarantees.

The target is not to silence tools mechanically. The target is to make every
remaining `quality.full` failure either fixed, converted into a narrow
documented policy decision, or excluded by an explicit local configuration that
is defensible for this project.

Phase 35's default exit target is a separate fail-mode local alias, likely
`mix quality.agent`, while `mix quality.full` remains report-friendly for
discovery. This phase does not add CI wiring; the quality gate is intended for
agentic local cleanup tasks before deploy or release handoff when useful.

## Current Baseline

Captured on 2026-05-23 with `mix quality.full` in report mode:

- `quality.size`: passes, but reports 9 warning-level files:
  - `test/chatbot_hub_ve/chat_response_test.exs`: 1,488 lines
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`: 1,467 lines
  - `lib/chatbot_hub_ve/admin_operations.ex`: 1,247 lines
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`: 1,129 lines
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`:
    1,036 lines
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`: 924 lines
  - `lib/chatbot_hub_ve/chat.ex`: 893 lines
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`: 893 lines
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`: 868 lines
- `quality.deps`: fails on advisory baseline:
  - `cowlib` 2.16.1, low severity cookie request header injection advisory
  - `decimal` 2.4.1, moderate severity unbounded exponent advisory, patched in
    `3.0.0`
- `quality.security`: fails Sobelow:
  - high-confidence missing secure browser headers on `:widget_frame`
  - high-confidence missing CSP on `:browser`
  - medium-confidence `send_file` traversal in widget embed controller
  - low-confidence file path findings in assistant evaluation corpus/report
  - low-confidence `String.to_atom` findings in economics/admin filters
- `quality.credo`: fails with 7 warnings, 103 refactoring opportunities, 185
  readability issues, and 24 software design suggestions.
- `quality.dialyzer`: fails with 28 findings, mostly impossible patterns,
  guard failures, opaque `MapSet`/`Ecto.Multi` warnings, response shape type
  mismatches, and a `File.stream!/3` contract issue in the size task.
- `quality.docs`: fails Doctor with very low project-wide coverage:
  - total doc coverage: 10.7%
  - total moduledoc coverage: 19.3%
  - total spec coverage: 8.8%

## Implementation Checkpoint

Local implementation completed on 2026-05-23 before staging deployment:

- Added `mix quality.agent` as the separate fail-mode full quality gate.
- Kept `mix quality.full` report-friendly for agentic finding discovery.
- Updated `quality.baseline` so full/report modes use the same named
  `quality.*` policy aliases that agents can run independently.
- Upgraded `decimal` from `2.4.1` to `3.1.0` with an explicit override and
  upgraded Doctor from `0.22.0` to `0.23.0`.
- Added a narrow `.mix_audit.ignore` entry for the `cowlib` advisory because
  no patched release is listed as of this checkpoint.
- Added route-level CSP and secure browser headers for browser and widget frame
  pipelines, with controller tests covering the browser page, widget frame, and
  public widget loader.
- Replaced unsafe dynamic atom conversion in admin/economics filters with
  explicit key mapping.
- Fixed all current Dialyzer findings through public constructors, dead-branch
  removal, corrected `File.stream!/3` usage, opaque-type cleanup, and tighter
  provider/runtime shape handling.
- Configured Doctor for project-owned business/runtime signal while excluding
  generated Phoenix/web/test-support surfaces from the enforced local gate.
- `mix quality.agent` passes with 6/6 checks. `quality.size` still reports the
  existing 9 warning-level large files, but there are no failure-level size
  files.
- `mix precommit` passes with 488 tests and 0 failures.

## Staging Checkpoint

Completed on 2026-05-23 against runtime commit `e84e6f7`:

- Deployed staging backend version
  `e84e6f7581629706628f73984abf33a679d48af9`.
- `/up` returned healthy for `http://82.39.186.26:34160/up`.
- Chromium staging widget smoke passed 2/2 focused tests for storefront shell
  rendering and compact cart-overlap behavior.
- Semantic RAG gate passed for tenant `ten_g6PuNsp2Cjaz4cpT`: Bumblebee
  serving was running, semantic-ready was true, and active local-hash, pending,
  and failed chunks were all zero.
- Cerebras two-turn widget-path QA passed:
  - Session `chat_sess_DEeNB-Mp0NmVQV-d52aYQpa6`.
  - Greeting turn completed planner-only with attempt `640` and skipped answer
    step.
  - Catalog turn completed planner/tool/final-answer with attempts `641` and
    `642`.
  - Strict structured output was recorded, and no contract failures were
    recorded.
- OpenRouter paid `openai/gpt-oss-120b` two-turn widget-path QA passed:
  - Session `chat_sess_7AW-PSvnMmLHX0IVRLiQckcG`.
  - Greeting turn completed planner-only with attempt `645` and skipped answer
    step.
  - Catalog turn completed planner/tool/final-answer with attempts `646` and
    `647`.
  - Strict structured output, `provider.require_parameters=true`, and reasoning
    metadata were recorded, with no contract failures.
- Staging widget settings were left on the production-like OpenRouter route
  `openrouter/openai/gpt-oss-120b` with the default prompt-budget behavior.

## Goals

- Make `quality.deps`, `quality.security`, `quality.credo`,
  `quality.dialyzer`, and `quality.docs` pass through actual fixes or narrow
  documented policy.
- Keep `mix precommit` fast and behavior-focused unless a check is proven fast
  enough for normal local handoff.
- Add a separate full quality enforcement path, likely `mix quality.agent`,
  after the baseline is clean, while keeping `mix quality.full` in report mode
  for discovery.
- Preserve all tenant, widget, provider, RAG, audit, and staging behavior.
- Keep public docs/specs meaningful: document public contracts and behaviours,
  use `@moduledoc false` or `@doc false` for intentionally internal modules.
- Configure Doctor around real business/runtime code. Generated Phoenix
  modules, test support, and purely internal helpers should be intentional
  internals or exclusions unless they expose project-owned behavior.
- Reduce warning-level large-file debt where it creates review or maintenance
  risk, without reopening Phase 34's runtime decomposition scope.

## Non-Goals

- Do not change chatbot answer behavior, provider routing, structured-output
  schemas, prompt wording, or widget public contracts unless a quality finding
  exposes a real bug.
- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior.
- Do not globally suppress Credo, Sobelow, Dialyzer, MixAudit, or Doctor just
  to make a command green.
- Do not move slow checks into `mix precommit` until runtime and developer
  workflow impact are measured.
- Do not split or over-document generated Phoenix, test/support, or framework
  glue modules mechanically when a focused Doctor policy is the safer signal.
- Do not add CI workflow wiring in Phase 35; the full gate is a local
  agentic/deploy-handoff tool.
- Do not perform broad dependency upgrades without an isolated risk review,
  lockfile diff, and targeted regression tests.

## Prerequisites

- Local database and dependencies are available for `mix precommit`.
- Dialyzer PLT exists or can be rebuilt by `mix dialyzer`.
- Staging deploy access remains available for security-header/browser smoke
  checks when browser-facing routes change.
- Any dependency upgrade that touches transitive core packages must be tested
  against the current Phoenix/Ecto/Oban/Req runtime.

## Sprint 1: Baseline Policy And Security First

**Goal**: Fix the highest-risk quality failures first and turn security/deps
results into a clean, auditable baseline.

**Demo/Validation**:

- `mix quality.deps` passes or has a documented no-patch acceptance with a
  narrow expiry.
- `mix quality.security` passes or only reports explicitly documented,
  non-browser, non-user-input false positives.
- Browser/widget/admin smoke still works after header changes.

### Task 1.1: Capture Baseline Snapshot And Enforcement Target

- **Location**:
  - `docs/phase-35-quality-full-baseline-hardening-and-local-agentic-ratchet-plan.md`
  - optional `docs/quality-full-baseline.md`
- **Description**: Convert the current `mix quality.full` output into a
  durable checklist with owners, categories, and pass/fail exit criteria for a
  separate local agentic quality gate.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Baseline categories match current `quality.full` output.
  - Exit target is `mix quality.agent` or an equivalent local fail-mode alias
    that runs the full suite.
  - `mix quality.full` remains report-friendly for finding discovery.
  - No CI workflow is added or required.
  - Any accepted risk has a reason, owner, and revisit trigger.
- **Validation**:
  - `mix quality.full`
  - `mix quality.baseline --mode fail --suite full`
  - Documentation review.

### Task 1.2: Resolve Dependency Advisories

- **Location**:
  - `mix.exs`
  - `mix.lock`
  - dependency-related tests as needed
- **Description**: Triage `cowlib` and `decimal` advisories. Prefer safe
  upgrades, but document blockers when a patched version requires a larger
  ecosystem upgrade.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `decimal` advisory is resolved by upgrade or documented with the exact
    dependency constraint that blocks `3.0.0`.
  - `cowlib` advisory is resolved if a patched release is available; otherwise
    a documented risk acceptance explains exposure and mitigation.
  - Lockfile changes are minimal and intentional.
- **Validation**:
  - `mix deps.audit`
  - `mix deps.unlock --unused`
  - `mix test`
  - Targeted smoke for any dependency owner package that changes.

### Task 1.3: Add Secure Browser And Widget Headers

- **Location**:
  - `lib/chatbot_hub_ve_web/router.ex`
  - `lib/chatbot_hub_ve_web/plugs/*` if a dedicated header plug is useful
  - controller/conn tests for browser, admin, widget frame, widget API routes
- **Description**: Add route-appropriate security headers and CSP without
  breaking the embeddable widget iframe contract.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Admin/browser routes include a default CSP and secure browser headers.
  - Widget frame routes include headers compatible with tenant embedding and
    origin validation.
  - Header policy does not expose tokens, provider data, or raw messages.
  - Tests assert the relevant headers on representative routes.
- **Validation**:
  - `mix quality.security`
  - `mix test test/chatbot_hub_ve_web/**/*`
  - Browser/widget smoke if CSP or frame embedding behavior changes.

### Task 1.4: Harden `send_file`, File Paths, And Atom Conversion Findings

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/widget/embed_controller.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/corpus.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/report.ex`
  - `lib/chatbot_hub_ve/usage/economics_calculator.ex`
  - `lib/chatbot_hub_ve_web/live/admin/catalog_live/index.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/index.ex`
- **Description**: Replace dynamic file/atom behavior with allowlisted path and
  key handling, or add narrow Sobelow ignores only after proving no untrusted
  input reaches the call.
- **Dependencies**: Task 1.3 where route behavior overlaps.
- **Acceptance Criteria**:
  - Widget embed serving uses a fixed allowlisted asset path.
  - Evaluation report/corpus paths are constrained to intended local
    directories or documented as trusted CLI-only inputs.
  - `String.to_atom` on user-controlled/filter keys is replaced with safe
    existing atom mapping.
  - No new atoms can be created from request params.
- **Validation**:
  - `mix quality.security`
  - Focused controller/LiveView/context tests.
  - `mix precommit`.

## Sprint 2: Dialyzer Truth Pass

**Goal**: Make Dialyzer useful by fixing the 28 current findings instead of
normalizing type noise.

**Demo/Validation**:

- `mix quality.dialyzer` passes.
- Any ignore is narrow, documented, and backed by a code comment or test.

### Task 2.1: Fix Opaque Struct And Collection Warnings

- **Location**:
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/corpus.ex`
  - `lib/chatbot_hub_ve/operations/model_audit.ex`
  - `lib/mix/tasks/quality.module_size.ex`
- **Description**: Replace hand-built opaque structs and ambiguous collection
  shapes with public constructors and typed helpers.
- **Dependencies**: Sprint 1, because dependency upgrades can affect Dialyzer.
- **Acceptance Criteria**:
  - `Ecto.Multi` is built through public API constructors.
  - `MapSet` values are created through `MapSet.new/1` where Dialyzer can see
    the opaque type.
  - `File.stream!/3` usage matches the documented contract.
- **Validation**:
  - `mix quality.dialyzer`
  - Focused tests for changed modules.

### Task 2.2: Remove Impossible Patterns And Dead Branches

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `lib/chatbot_hub_ve/chat/workers/retention_worker.ex`
  - `lib/chatbot_hub_ve/llm/provider_correlation.ex`
  - `lib/chatbot_hub_ve/llm/provider_pacer.ex`
  - controllers/live views listed by Dialyzer
- **Description**: Remove or rewrite branches Dialyzer proves unreachable,
  preserving public behavior and tests.
- **Dependencies**: Task 2.1 can run in parallel for unrelated files.
- **Acceptance Criteria**:
  - No guard can only compare a known list/integer/map to `nil` or `[]`.
  - Retention worker and controller branches reflect actual return types.
  - Provider correlation/pacer fallback branches are either reachable by type or
    removed.
- **Validation**:
  - `mix quality.dialyzer`
  - Focused tests for each changed behavior boundary.

### Task 2.3: Normalize Provider Response Error Types

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - related provider tests
- **Description**: Align provider response parsing errors with the actual error
  shapes returned by helper functions.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Provider code no longer matches impossible `%LLM.Error{}` branches where
    helpers return atoms.
  - Tests still cover missing content, invalid response, timeout, HTTP error,
    and structured-output contract failures.
- **Validation**:
  - Provider-focused tests.
  - `mix quality.dialyzer`.

### Task 2.4: Add Specs Where They Clarify Public Contracts

- **Location**:
  - modules touched in Tasks 2.1-2.3
- **Description**: Add targeted `@spec` and `@type` declarations only where
  they help Dialyzer and future maintainers understand the contract.
- **Dependencies**: Tasks 2.1-2.3.
- **Acceptance Criteria**:
  - Specs describe public context/domain APIs and behaviour callbacks.
  - Specs do not over-constrain dynamic Phoenix internals.
  - No broad `.dialyzer_ignore.exs` is introduced unless unavoidable.
- **Validation**:
  - `mix quality.dialyzer`
  - `mix precommit`.

## Sprint 3: Credo Correctness And Complexity Reduction

**Goal**: Reduce Credo strict findings through small behavior-preserving
refactors, then decide whether any style rule needs a local policy config.

**Demo/Validation**:

- `mix quality.credo` passes.
- Refactors are covered by existing or focused tests.

### Task 3.1: Fix Credo Warnings First

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
- **Description**: Fix warnings that are more likely to hide correctness or
  efficiency issues, including unused `List` return values and avoidable
  `length/1` checks.
- **Dependencies**: Sprint 2 for overlapping files.
- **Acceptance Criteria**:
  - Credo warning count is zero.
  - Any intentional ignored return value is explicit.
- **Validation**:
  - `mix quality.credo`
  - Focused chat runtime tests.

### Task 3.2: Apply Mechanical Readability Refactors In Low-Risk Batches

- **Location**:
  - files reported by Credo for simple `with`/`case`, `cond`/`if`, and
    `Enum.filter`/`Enum.reject` simplifications
- **Description**: Handle simple readability findings in small batches, keeping
  diffs reviewable and avoiding semantic changes.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Each batch touches cohesive modules only.
  - Tests relevant to touched modules pass.
  - No formatting-only churn outside touched files.
- **Validation**:
  - `mix quality.credo`
  - Focused tests per batch.
  - `mix precommit` at sprint end.

### Task 3.3: Reduce Complexity In Hot Runtime And Provider Modules

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`
  - `lib/chatbot_hub_ve/llm/response.ex`
  - other Credo complexity findings
- **Description**: Extract small private helpers or focused modules where
  complexity findings indicate real readability risk.
- **Dependencies**: Tasks 3.1-3.2.
- **Acceptance Criteria**:
  - Cyclomatic complexity/deep nesting findings are removed without changing
    provider, retry, token, or audit behavior.
  - Characterization tests cover any extracted runtime branch.
- **Validation**:
  - Provider/runtime focused tests.
  - `mix quality.credo`
  - `mix precommit`.

### Task 3.4: Add Credo Policy Only For Intentional Project Choices

- **Location**:
  - `.credo.exs` if needed
  - `docs/phase-35-quality-full-baseline-hardening-and-local-agentic-ratchet-plan.md`
- **Description**: If strict Credo still flags intentional Phoenix or test
  patterns after real findings are fixed, add a narrow config with rationale.
- **Dependencies**: Tasks 3.1-3.3.
- **Acceptance Criteria**:
  - No config change hides broad categories without explanation.
  - Generated/test/helper exceptions are narrow.
- **Validation**:
  - `mix quality.credo`
  - Documentation review.

## Sprint 4: Documentation And Specs Gate

**Goal**: Turn Doctor from a noisy baseline into a realistic documentation and
spec gate for production-facing modules.

**Demo/Validation**:

- `mix quality.docs` passes.
- Public context/domain/provider APIs have useful docs/specs.
- Internal modules are intentionally marked internal instead of left ambiguous.

### Task 4.1: Define Doctor Policy

- **Location**:
  - `.doctor.exs`
  - `docs/phase-35-quality-full-baseline-hardening-and-local-agentic-ratchet-plan.md`
- **Description**: Configure Doctor around the project's actual boundaries:
  public contexts, behaviours, controllers/plugs, Mix tasks, and internal
  modules. The policy should focus on project-owned business/runtime logic,
  not generated Phoenix code, test support, or framework glue that does not
  expose business behavior.
- **Dependencies**: Sprint 2 and Sprint 3, because specs and refactors can
  change public surfaces.
- **Acceptance Criteria**:
  - Generated Phoenix modules, test support, and intentionally internal modules
    are excluded or marked internal with a clear policy.
  - Required coverage thresholds are ambitious but achievable.
  - The policy does not let public business APIs remain undocumented.
- **Validation**:
  - `mix doctor --raise`
  - Documentation review.

### Task 4.2: Document Public Contexts And Behaviour Boundaries

- **Location**:
  - `lib/chatbot_hub_ve/accounts.ex`
  - `lib/chatbot_hub_ve/api_keys.ex`
  - `lib/chatbot_hub_ve/tenants.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/**/*.ex`
  - `lib/chatbot_hub_ve/ecommerce*.ex`
  - `lib/chatbot_hub_ve/rag/**/*.ex`
- **Description**: Add concise `@moduledoc`, `@doc`, `@spec`, and `@type`
  coverage for public APIs and behaviours.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Docs explain tenant scoping, token secrecy, read-only e-commerce limits,
    provider contracts, and public return shapes where relevant.
  - Specs match actual tests and Dialyzer expectations.
- **Validation**:
  - `mix quality.docs`
  - `mix quality.dialyzer`.

### Task 4.3: Mark Internal Runtime/LiveView Modules Deliberately

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/**/*.ex`
  - `lib/chatbot_hub_ve_web/live/**/*.ex`
  - `lib/chatbot_hub_ve_web/controllers/**/*.ex`
  - `lib/mix/tasks/*.ex`
- **Description**: Add useful module docs for operational modules and
  `@moduledoc false` for purely internal implementation modules.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Doctor no longer reports missing moduledocs for intentional internals.
  - Admin/widget controller docs call out security and tenant assumptions where
    useful.
- **Validation**:
  - `mix quality.docs`
  - Relevant controller/LiveView tests if docs/specs expose inconsistencies.

## Sprint 5: Size Warning Debt And Reviewability

**Goal**: Reduce or justify warning-level large files so the size gate remains
a useful signal after Phase 35.

**Demo/Validation**:

- `mix quality.size` passes with either fewer warnings or documented
  justifications.
- No file exceeds the fail threshold.

### Task 5.1: Split Large Test Files By Behaviour

- **Location**:
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Split large tests into focused files around planner-only,
  planned-answer, widget session, streaming/turns, and error behavior.
- **Dependencies**: Sprint 3 for any changed runtime branches.
- **Acceptance Criteria**:
  - Test names remain descriptive and traceable.
  - No coverage is removed.
  - File-size warning count decreases.
- **Validation**:
  - Split test files.
  - `mix quality.size`
  - `mix precommit`.

### Task 5.2: Reduce Remaining Evaluator/Admin Monoliths

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - admin LiveViews reported by the size gate
- **Description**: Extract cohesive helpers only where there is a real boundary:
  queries, rendering data, filters, audit projections, evaluation orchestration,
  or report assembly.
- **Dependencies**: Sprints 2-4.
- **Acceptance Criteria**:
  - Public behaviour is preserved.
  - Extracted modules have focused tests and docs/specs consistent with Sprint
    4 policy.
  - Warning-level files trend down or have documented reason to remain.
- **Validation**:
  - Focused admin/evaluation tests.
  - `mix quality.size`
  - `mix quality.docs`
  - `mix precommit`.

### Task 5.3: Decide Size Gate Ratchet

- **Location**:
  - `mix.exs`
  - `lib/mix/tasks/quality.module_size.ex`
  - docs
- **Description**: Decide whether the warning threshold should remain a report
  signal or become stricter for new files through an allowlist/ratchet.
- **Dependencies**: Tasks 5.1-5.2.
- **Acceptance Criteria**:
  - Fail threshold remains enforced.
  - Warning threshold policy is documented.
  - New large files are hard to introduce accidentally.
- **Validation**:
  - `mix quality.size`
  - Mix task tests.

## Sprint 6: Local Agentic Gate Enforcement And Handoff

**Goal**: Convert the cleaned baseline into an enforceable local agentic gate
and prove the application still works in staging where relevant.

**Demo/Validation**:

- `mix quality.agent` or the chosen equivalent fail-mode full quality command
  passes locally.
- `mix precommit` remains practical.
- Staging health and targeted smoke checks pass.

### Task 6.1: Add Or Ratchet Full Quality Alias

- **Location**:
  - `mix.exs`
  - `test/mix/tasks/quality_baseline_test.exs`
  - docs/runbook
- **Description**: Add a separate fail-mode full gate, likely
  `mix quality.agent`, after the baseline is clean. Keep `mix quality.full` in
  report mode so agents can inspect all findings without ending the task early.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - The enforced command runs size, dependency audit, Sobelow, Credo, Dialyzer,
    and Doctor.
  - `mix quality.full` remains available for local triage and finding
    discovery.
  - Tests cover dry-run output and failure behavior.
- **Validation**:
  - `mix quality.agent`
  - `mix quality.full`
  - `mix quality.baseline --mode fail --suite full`
  - Mix task tests.

### Task 6.2: Document Local Agentic Handoff

- **Location**:
  - deployment/runbook docs
  - `docs/phase-35-quality-full-baseline-hardening-and-local-agentic-ratchet-plan.md`
- **Description**: Document when an agent should run `mix quality.full` for
  discovery and when it should run `mix quality.agent` for fail-mode handoff.
  Do not add CI workflow files in Phase 35.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Release/deploy handoff docs name the local quality commands and expected
    pass/fail behavior.
  - No secrets are required for quality checks.
  - Slow checks are separated from fast precommit.
- **Validation**:
  - Local command run.
  - Documentation review.

### Task 6.3: Final Review Gate, Deploy, And Smoke

- **Location**:
  - docs/runbook
  - staging environment
- **Description**: Perform final review, deploy if code changed since last
  staging checkpoint, and smoke critical paths.
- **Dependencies**: Tasks 6.1-6.2.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - Full quality enforcement command passes.
  - `/up` staging health passes after deployment.
  - Browser smoke is run for CSP/header changes.
  - Live-widget LLM QA is only required if chatbot/provider runtime changed.
- **Validation**:
  - `mix precommit`
  - full quality command
  - staging `/up`
  - targeted browser/widget/admin smoke as applicable.

## Testing Strategy

- Use focused tests for each changed boundary before broad checks.
- Run `mix precommit` at every sprint handoff.
- Run the relevant `quality.*` command for the sprint:
  - Sprint 1: `mix quality.deps`, `mix quality.security`
  - Sprint 2: `mix quality.dialyzer`
  - Sprint 3: `mix quality.credo`
  - Sprint 4: `mix quality.docs`
  - Sprint 5: `mix quality.size`
  - Sprint 6: `mix quality.agent` or equivalent fail-mode full quality command
- Use compact browser QA for CSP/header changes and admin/widget route changes.
- Use staging LLM QA only if a sprint touches chatbot runtime/provider behavior;
  most Phase 35 work should not require live LLM attempts.

## Potential Risks And Gotchas

- **Dependency upgrade blast radius**: `decimal` 3.0 may be blocked by Ecto or
  other dependencies. Mitigate with explicit constraint review and minimal
  lockfile diffs.
- **CSP breaks widget embedding**: The widget frame has different requirements
  than admin/browser routes. Mitigate with route-specific header tests and
  browser smoke against the real iframe flow.
- **Quality tools create false positives**: Fix real issues first; only add
  narrow config/ignores with a documented reason and a test where possible.
- **Doctor scope is too broad by default**: Configure policy around public
  business/runtime APIs and intentional internals instead of adding noisy docs
  to generated Phoenix modules or test support.
- **Credo refactors change behavior**: Batch by module, keep diffs small, and
  run focused tests after each batch.
- **Dialyzer changes expose hidden contract bugs**: Treat type findings as
  behavioral clues, especially around provider response parsing and retention
  jobs.
- **Precommit becomes too slow**: Keep slow checks in the local agentic full
  gate unless the team explicitly chooses otherwise.

## Resolved Planning Decisions

1. Keep `mix quality.full` report-friendly and add a separate local fail-mode
   alias, expected to be `mix quality.agent`, for agentic cleanup and handoff.
2. Configure Doctor to focus on real project-owned business/runtime logic.
   Generated Phoenix modules, test support, and purely internal helpers should
   be intentional internals or exclusions unless they expose business behavior.
3. Do not add CI wiring in Phase 35. The quality gate remains a local command
   for agentic tasks before deploy or release handoff when useful.

## Rollback Plan

- Keep each sprint independently committable.
- If a dependency upgrade regresses behavior, revert only the lockfile/dependency
  commit and document the advisory blocker.
- If CSP/header changes break staging widget embedding, revert that header plug
  and keep tests that reproduce the failure before retrying.
- If Credo/Dialyzer refactors regress runtime behavior, revert the small batch
  while preserving characterization tests.
- If Doctor enforcement proves too broad, keep docs/spec improvements and revise
  `.doctor.exs` policy in a separate commit.
- If full gate enforcement blocks urgent releases, keep `quality.full` in
  report mode and document the remaining failing `quality.agent` command until
  the blocking sprint is fixed.
