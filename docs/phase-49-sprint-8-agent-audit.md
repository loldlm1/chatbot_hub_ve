# Phase 49 Sprint 8 Agent Audit

Date: 2026-06-05

Scope:

- `lib/chatbot_hub_ve/llm/**`
- `lib/chatbot_hub_ve/chat/runtime/**`
- `lib/chatbot_hub_ve/agent_memory/**`
- `lib/chatbot_hub_ve/operations/assistant_evaluation/**`
- Phase 49 staging and deployment docs

## Executive Summary

Overall status: PASS after remediation.

Main risk found: attempt metadata redaction was key-based but not consistently
value-based for persisted chat and AgentMemory attempt metadata.

Highest-impact fix: both `LLM.Attempts` and
`AgentMemory.ReasoningAttempts` now redact token-like values, remove hidden
reasoning keys, trim metadata keys, bound strings to 500 characters, and bound
lists to 50 entries before persistence.

## Findings

| Severity | Area | Finding | Evidence | Status |
|---|---|---|---|---|
| High | Attempt metadata privacy | Persisted chat and AgentMemory attempt metadata dropped sensitive key names, but allowed values under otherwise safe keys were only length-capped or preserved. A provider/runtime metadata value containing a bearer token, widget token, hidden reasoning key, or raw nested key could survive into Postgres and later reports. | Pre-fix affected paths were `LLM.Attempts.safe_metadata/1` and `AgentMemory.ReasoningAttempts.safe_metadata/1`. The fixed chat path is now value-redacted and hidden-reasoning aware at `lib/chatbot_hub_ve/llm/attempts.ex:324`, `lib/chatbot_hub_ve/llm/attempts.ex:368`, and `lib/chatbot_hub_ve/llm/attempts.ex:377`. The fixed AgentMemory path is now value-redacted and hidden-reasoning aware at `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:216`, `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:250`, and `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:263`. Regression tests are at `test/chatbot_hub_ve/llm/attempts_test.exs:143` and `test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs:117`. | Fixed |

## Reviewed No-Change Areas

- Tenant scoping: chat attempts enforce tenant ownership before mutation in
  `LLM.Attempts.ensure_attempt_tenant/2`; AgentMemory reasoning attempts enforce
  tenant ownership before mutation and listing in `ReasoningAttempts`.
- Retry and fallback correctness: `AttemptRetryPolicy` keeps retry decisions
  pure, caps same-route retry budget, caps max attempts, and strips pinned route
  fields before ordered fallback. Chat runtime preserves the Sprint 13 fallback
  behavior by falling through from structured contract retry to ordered route
  fallback when remaining candidates exist.
- Strict/tool separation: OpenRouter request building does not add tools when a
  response format is present, and existing tests cover strict attempts and tool
  attempts as separate execution modes.
- AgentMemory runtime alignment: `ReasoningAttemptRunner` delegates execution to
  `LLM.AttemptRuntime`, persists one safe reasoning attempt per runtime try, and
  keeps raw prompts/messages/provider bodies out of attempt records.
- Report safety: assistant evaluation reports serialize safe aggregate fields,
  per-case route diagnostics, and attempt-runtime diagnostics without provider
  request bodies or response bodies.
- Cost controls: live QA and per-message/daily budget checks remain in
  `LLM.BudgetPolicy`; retry paths expose retry/fallback counters and provider
  request counts in reports.
- Rollback posture: Sprint 8 changes are code-only metadata sanitization and
  docs. No database migration or public widget/API contract change was made.

## Required Changes

1. Fixed chat attempt metadata value redaction and hidden-reasoning filtering.
2. Fixed AgentMemory reasoning attempt metadata value redaction,
   hidden-reasoning filtering, string bounding, and list bounding.
3. Added focused regression tests for both persistence paths.

## Accepted Residual Risks

- Natural OpenRouter timeout/fallback behavior remains provider-state dependent.
  Local forced-failure tests and staging live reports are both required evidence.
- Attempt metadata remains diagnostic and allowlisted, but new future metadata
  keys still need review when added to avoid expanding sensitive surfaces.
- AgentMemory workers still rely on Oban retry boundaries plus bounded inner LLM
  retry budgets; this is acceptable while reports keep every provider attempt
  visible.

## Validation

- `mix test test/chatbot_hub_ve/llm/attempts_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs`
- Phase 49 focused slice:
  `mix test test/chatbot_hub_ve/llm/attempts_test.exs test/chatbot_hub_ve/llm/attempt_plan_metadata_test.exs test/chatbot_hub_ve/llm/attempt_runtime_test.exs test/chatbot_hub_ve/llm/attempt_runtime_contract_test.exs test/chatbot_hub_ve/llm/attempt_runtime_retry_test.exs test/chatbot_hub_ve/llm/attempt_runtime_route_pinning_test.exs test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempt_runner_test.exs test/chatbot_hub_ve/agent_memory/deriver_test.exs test/chatbot_hub_ve/agent_memory/acceptance_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- `mix precommit`
- Staging deploy:
  `ba135b9704403ba01f58f3e4f87f868885897e81`
- Staging health and migrations:
  `/up` returned healthy and release migrations reported `Migrations already up`.
- Final staging OpenRouter report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T114920Z-ten_g6PuNsp2Cjaz4cpT.json`
- Final staging report safety scan: clean for OpenRouter key literals,
  bearer-token patterns, ChatbotHubVe token patterns, authorization keys, raw
  provider keys or bodies, raw response keys, and hidden reasoning keys.

Browser QA: not applicable. Sprint 8 changed backend metadata persistence,
tests, and documentation only.
