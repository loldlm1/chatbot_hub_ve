# Plan: Phase 9 Context Compaction And Reasoning Policy

**Generated**: 2026-05-09
**Estimated Complexity**: Medium-High
**Status**: Implemented

## Overview

Phase 9 makes long-running chat sessions cheaper and more reliable by adding a durable context-compaction path and an explicit reasoning policy.

Phase 8 added real OpenRouter calls, streaming, prompt budgets, provider guards, and a basic compaction threshold. Phase 9 should turn that into an operational feature:

- Compact older redacted conversation turns before they bloat every provider request.
- Keep summaries small, structured, tenant-scoped, and safe to retain.
- Preserve the latest high-signal turns outside the summary.
- Use medium reasoning by default for LLM-backed compaction quality.
- Escalate to high reasoning only for rare compaction repair or high-risk sessions.
- Keep normal widget answers cost-aware by choosing the lowest reasoning effort that can answer correctly.

This phase is important before Admin Operations because admin screens should inspect real operational state, not introduce the compaction model for the first time. Once summaries, compaction jobs, and reasoning metadata are durable, Phase 10 can expose status and controls safely.

## Planning References

- OpenAI prompt caching guide: `https://platform.openai.com/docs/guides/prompt-caching`
- Anthropic context windows guide: `https://platform.claude.com/docs/en/build-with-claude/context-windows`
- Anthropic context editing and compaction guide: `https://platform.claude.com/docs/en/build-with-claude/context-editing`

Public provider docs support the pattern, not one universal production threshold. They generally recommend stable reusable prompt prefixes, active context curation, and compaction for long conversations. This app should use smaller app-owned budgets because widget chat has tight cost and latency constraints.

## Key Decisions

- Model max context is not the app budget. A model may support `100k+` tokens, but normal widget chat should not pay for that window.
- Keep Phase 8 per-request prompt policy:
  - target input budget: `5,120` tokens
  - normal input cap: `8,192` tokens
  - soft overflow: `10,240` tokens
  - hard cap: `12,288` tokens
- Start compaction around `12,000` accumulated redacted recent-message tokens.
- Force compaction or deterministic trimming around `16,000` accumulated redacted recent-message tokens.
- Target compact summaries around `2,000` tokens.
- Allow future per-tenant or per-session summary max up to `5,000` tokens only for unusually complex sessions.
- Preserve the current user message and most recent turns outside the compact summary.
- Keep provider reasoning content excluded and never persisted.
- Run LLM-backed compaction in Oban, not directly in the widget request path unless a future task explicitly chooses synchronous repair.
- Use deterministic local summary fallback only for tests and provider-unavailable paths; do not pretend the fallback has the same quality as LLM compaction.

## Reasoning Policy

Phase 9 should introduce an app-owned policy module instead of scattering effort strings across provider code.

- `low`: normal product Q&A when retrieval confidence is high, no tool repair is needed, and the answer is simple.
- `medium`: default for LLM-backed compaction, normal ambiguous support answers, multiple product comparisons, and answer synthesis from several grounded snippets.
- `high`: rare use for compaction repair, failed summary validation, high-value sessions, complex policy conflicts, or admin-triggered summary regeneration.

Reasoning must remain provider-private:

- Request `exclude: true` where the provider supports it.
- Do not return reasoning to widget clients.
- Do not store reasoning text, raw prompts, provider request bodies, or raw provider response bodies.
- Store only safe effort metadata such as `low`, `medium`, or `high`.

## Prerequisites

- Phase 8 OpenRouter provider integration is complete.
- `Chat` persists redacted bounded recent messages.
- `LLM.PromptBudget` exposes `session_compaction_min_tokens`, `session_compaction_max_tokens`, and `summary_target_tokens`.
- Oban is available for durable background work.
- Fake provider remains available for deterministic tests.

## Sprint 1: Summary Data Model And Policy

**Goal**: Add durable, tenant-scoped summary state without storing raw transcripts.

**Demo/Validation**:

- A chat session can have a current compact summary.
- Summary records can be queried only through tenant-scoped context functions.
- Raw message text and raw prompts are not stored in the summary table.

### Task 1.1: Add Chat Session Summary Schema

- **Location**:
  - `priv/repo/migrations/*_create_chat_session_summaries.exs`
  - `lib/chatbot_hub_ve/chat/session_summary.ex`
  - `lib/chatbot_hub_ve/chat.ex`
- **Description**: Add a `chat_session_summaries` table for compacted redacted session context.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Includes `tenant_id`, `chat_session_id`, `status`, `reason`, `summary_text_redacted`, `source_message_count`, `source_token_estimate`, `summary_token_estimate`, `source_started_at`, `source_ended_at`, `provider`, `model`, and safe metadata.
  - Enforces tenant ownership with foreign keys and indexes.
  - Stores no raw prompts, raw provider payloads, raw customer text, tokens, or credentials.
  - Supports one active/current summary per session through status or session reference.
- **Validation**:
  - Migration review for indexes, constraints, rollback behavior, and production safety.
  - Schema tests or context tests for changeset validation.

### Task 1.2: Add Compaction Policy Module

- **Location**:
  - `lib/chatbot_hub_ve/chat/compaction_policy.ex`
  - `test/chatbot_hub_ve/chat/compaction_policy_test.exs`
- **Description**: Centralize token thresholds and summary limits.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Uses config defaults:
    - trigger: `12,000`
    - force guard: `16,000`
    - summary target: `2,000`
    - summary max: `5,000`
  - Distinguishes `:not_needed`, `:schedule`, and `:required_before_provider_call`.
  - Counts only redacted recent-message state that would otherwise be carried forward.
  - Keeps current user message and latest turns outside compaction.
- **Validation**:
  - Unit tests for thresholds, max normalization, empty sessions, and boundary values.

### Task 1.3: Add Reasoning Policy Module

- **Location**:
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `test/chatbot_hub_ve/llm/reasoning_policy_test.exs`
- **Description**: Map app scenarios to provider reasoning effort.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Returns `low`, `medium`, or `high` with `exclude: true`.
  - Defaults LLM-backed compaction to `medium`.
  - Allows normal chat to stay `low` when retrieval confidence and complexity are low.
  - Allows high only for explicit repair or high-risk scenarios.
  - Rejects unknown reasoning efforts before provider calls.
- **Validation**:
  - Unit tests for normal chat, product comparison, compaction, compaction repair, and invalid effort.

## Sprint 2: Compaction Worker And Summary Generation

**Goal**: Generate compact summaries durably and safely in the background.

**Demo/Validation**:

- A session over the threshold schedules a compaction job.
- The worker generates or updates a summary through the `LLM` boundary.
- Provider failure leaves the session usable through deterministic trimming and retryable job metadata.

### Task 2.1: Add Compaction Worker

- **Location**:
  - `lib/chatbot_hub_ve/workers/chat_compaction_worker.ex`
  - `test/chatbot_hub_ve/workers/chat_compaction_worker_test.exs`
- **Description**: Add an Oban worker that compacts eligible redacted recent messages.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Enqueues by `tenant_id` and `chat_session_id`.
  - Uses Oban uniqueness to avoid duplicate compaction for the same session window.
  - Calls the `LLM` boundary with a compact summary prompt built from redacted messages only.
  - Uses medium reasoning by default.
  - Stores safe summary metadata and status.
  - Retries transient provider failures.
- **Validation**:
  - Tests for enqueueing, uniqueness, success, transient failure, permanent failure, and tenant isolation.

### Task 2.2: Add Summary Prompt Builder

- **Location**:
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/summary_prompt_builder_test.exs`
- **Description**: Build a bounded, structured compaction request.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Inputs are redacted messages, current summary, tenant/store safe metadata, and summary policy.
  - Prompt asks for stable facts, user preferences, unresolved questions, product interests, constraints, and excluded obsolete details.
  - Output is validated into an app-owned summary structure before persistence.
  - Current user message is not swallowed into the summary before it receives a response.
- **Validation**:
  - Tests for prompt shape, token bounds, redaction preservation, and invalid summary output.

### Task 2.3: Add Deterministic Test/Fallback Summarizer

- **Location**:
  - `lib/chatbot_hub_ve/chat/local_compactor.ex`
  - `test/chatbot_hub_ve/chat/local_compactor_test.exs`
- **Description**: Provide a deterministic local fallback for tests and provider-unavailable paths.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Produces a bounded redacted summary without external calls.
  - Marks metadata as fallback/local.
  - Does not claim semantic completeness.
  - Keeps tests deterministic without real OpenRouter calls.
- **Validation**:
  - Unit tests for empty input, long input, redacted values, and output bounds.

## Sprint 3: Chat Flow Integration

**Goal**: Use compact summaries in provider prompts while keeping widget latency predictable.

**Demo/Validation**:

- A long session sends compact summary plus latest turns to the provider.
- Request prompts stay under the normal cap unless explicit soft overflow is allowed.
- Sessions that need compaction are scheduled automatically.

### Task 3.1: Schedule Compaction From Chat Writes

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/chat_test.exs`
- **Description**: Schedule compaction after message writes when accumulated redacted tokens cross the trigger.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Schedules at `12,000` accumulated redacted recent-message tokens.
  - Does not block the widget request on normal scheduling.
  - Records safe metadata that a compaction was scheduled.
  - Avoids duplicate jobs for the same message window.
- **Validation**:
  - Context tests for below threshold, at threshold, duplicate scheduling, and tenant isolation.

### Task 3.2: Enforce Forced Compaction Guard Before Provider Calls

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/chat_stream_response_test.exs`
- **Description**: Prevent oversized long-session state from reaching OpenRouter.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - At `16,000` accumulated redacted recent-message tokens, provider calls use an existing summary or deterministic emergency trimming.
  - Current user message, system instructions, tenant scope, and required safety instructions are never dropped.
  - Public widget errors remain safe if a provider call cannot proceed.
- **Validation**:
  - Tests for forced guard, emergency trimming, no current-message loss, and safe public error.

### Task 3.3: Update Prompt Builder To Use Current Summary

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Assemble provider context from current summary plus latest turns and RAG snippets.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Prompt order remains stable for cache-friendly prefixes.
  - Summary is included before latest recent turns.
  - Latest turns remain bounded by token budget.
  - RAG snippets and citations still shrink before safety/system context.
- **Validation**:
  - Tests for prompt order, summary inclusion, recent-turn trimming, RAG trimming, and hard-cap behavior.

### Task 3.4: Apply Reasoning Policy To Provider Requests

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `lib/chatbot_hub_ve/chat.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Replace static reasoning config with app-owned reasoning decisions.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Normal simple chat can request `low`.
  - Product comparison or uncertain grounded synthesis can request `medium`.
  - Compaction uses `medium`.
  - High requires an explicit policy reason.
  - Reasoning remains excluded from provider response storage.
- **Validation**:
  - Unit tests and chat response tests for policy selection.

## Sprint 4: Tests, Docs, And Operational Safety

**Goal**: Make compaction auditable without exposing private content.

**Demo/Validation**:

- Tests prove compaction is tenant-scoped, bounded, and secret-safe.
- Docs explain thresholds, reasoning use, and how Phase 10 can expose status.

### Task 4.1: Add Security And Logging Tests

- **Location**:
  - `test/chatbot_hub_ve/chat/*`
  - `test/chatbot_hub_ve/llm/*`
- **Description**: Cover privacy boundaries around compaction and reasoning.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Raw prompts are not persisted.
  - Raw provider payloads are not persisted.
  - Provider reasoning text is not persisted.
  - Cross-tenant summary access fails.
  - Tokens and credentials do not appear in summary metadata.
- **Validation**:
  - Focused security tests and `mix precommit`.

### Task 4.2: Update Documentation

- **Location**:
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Document Phase 9 behavior and the Phase 10 admin dependency.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Docs explain `12,000` trigger, `16,000` forced guard, `2,000` summary target, and future `5,000` summary max.
  - Docs explain low, medium, and high reasoning policy.
  - Docs state compaction uses redacted messages only.
  - Roadmap keeps Admin Operations as Phase 10.
- **Validation**:
  - Documentation review.

### Task 4.3: Add Manual Validation Notes

- **Location**:
  - `README.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Document how to inspect compaction behavior locally without provider calls.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Includes test commands for compaction policy, worker, prompt builder, and chat response.
  - Explains fake/local summarizer behavior.
  - Explains that real OpenRouter compaction requires `OPENROUTER_API_KEY`.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Focused policy tests:
  - `mix test test/chatbot_hub_ve/chat/compaction_policy_test.exs`
  - `mix test test/chatbot_hub_ve/llm/reasoning_policy_test.exs`
- Focused worker tests:
  - `mix test test/chatbot_hub_ve/workers/chat_compaction_worker_test.exs`
- Focused prompt tests:
  - `mix test test/chatbot_hub_ve/chat/summary_prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- Focused chat tests:
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - `mix test test/chatbot_hub_ve/chat_stream_response_test.exs`
- Final gate:
  - `mix precommit`

No test should call real OpenRouter. Real compaction quality checks belong to a manual benchmark or smoke test when budget is available.

## Potential Risks And Gotchas

- **Summary quality loss**: Compaction is lossy. Mitigate by preserving latest turns, validating structured summaries, and using medium reasoning for compaction by default.
- **Cost creep from medium reasoning**: Medium reasoning should be the default for compaction, not a reason to fill large context windows on every chat message. Normal chat still needs cost-aware effort selection.
- **Compaction race conditions**: New messages can arrive while a worker is summarizing. Mitigate with source message bounds, optimistic status updates, and uniqueness keys.
- **Stale summaries**: A summary can become obsolete after new turns. Mitigate with source message sequence/time bounds and current-summary selection rules.
- **Privacy leakage**: Summaries can accidentally reintroduce sensitive content. Mitigate by compacting redacted messages only and validating output before persistence.
- **Provider failures**: OpenRouter may fail or rate limit. Mitigate with retryable Oban jobs and deterministic emergency trimming for widget continuity.
- **Prompt cache invalidation**: Frequent summary rewrites change prompt prefixes. Mitigate by keeping system/tool prefixes stable and placing variable session content later in the prompt.

## Rollback Plan

- Disable compaction scheduling by config and continue using Phase 8 prompt trimming.
- Keep fake/local summarizer for deterministic operation if OpenRouter compaction is unstable.
- Ignore inactive summary records without deleting them.
- Revert provider reasoning policy to the static Phase 8 config if dynamic routing causes provider incompatibility.
- Keep Admin Operations blocked until summary records and reasoning metadata are stable enough to expose.
