# Plan: Phase 46 Sprint 9 OpenRouter Validator Follow-Up

**Generated**: 2026-05-31
**Estimated Complexity**: High

## Overview

Sprint 8 deployed Phase 46 to staging, but the model-admission acceptance was
not fully green because newly added current models failed strict planner schema
checks, while the strongest seeded candidate passed four gates and then failed
the workflow gate under validator-specific native-tool loop conditions.

Sprint 9 closes that gap by making the validator workflow gate deterministic:
the `native_tool` gate proves native tool-call capability, and the
`real_workflow` gate proves the production planner/final-answer runtime path for
the exact model with zero hidden fallback candidates.

## Sprint 9: Deterministic Model Admission Signoff

**Goal**: Make Phase 46 model admission produce a reliable safe five-gate report
in staging without weakening tenant route safety.

**Demo/Validation**:

- Local validator tests pass.
- Staging deploy runs the Sprint 9 image.
- A known-good route produces all five safe gate summaries.
- A known-bad route still fails safely and respects retry discard limits.
- Widget strict-schema report still shows planner/tool/final phases and zero
  hidden model fallback candidates.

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
  - Known-bad report fails safely with retry discard behavior.
  - Widget report still has planner/tool/final phases and no hidden fallback.
- **Validation**:
  - `curl /up`
  - `kamal app details -d staging`
  - safe validator eval
  - safe strict-schema report

## Rollback Plan

- Revert the Sprint 9 commit to restore the stricter native-tool workflow gate.
- Reset `OPENROUTER_VALIDATION_MAX_LIVE_ATTEMPTS` to the prior staging cap if
  provider spend needs to be minimized immediately.
