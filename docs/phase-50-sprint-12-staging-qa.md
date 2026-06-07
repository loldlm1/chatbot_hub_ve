# Phase 50 Sprint 12 Staging QA

**Date**: 2026-06-06
**Decision**: GO for Sprint 13

## Release

- Rails storefront: `http://82.39.186.26:34159`
- Chatbot Hub: `http://82.39.186.26:34160`
- Tenant: `ten_g6PuNsp2Cjaz4cpT`
- Final deployed Sprint 12 release:
  `31566e3126a1791852f36216ee6e8e4c51e6e501`
- Application candidate validated by the live workflow before the report-only
  closure change: `5494d20`
- Original rollback version:
  `ba135b9704403ba01f58f3e4f87f868885897e81`
- Intermediate QA release: `44daf49`
- Deployment method: direct-port maintenance window with
  `kamal app stop -d staging && kamal deploy -d staging`

The final release migration command completed with `Migrations already up`.
Hub `/up` returned healthy, Rails returned HTTP `200`, and the active
`KAMAL_VERSION` matched the deployed candidate at each live QA run.

## Preflight

- `mix precommit`: `839` tests, `0` failures.
- `npm --prefix assets run typecheck`: passed.
- `mix assets.build`: passed.
- Local mocked retry-state Playwright: `2` passed.
- Semantic index: ready, with no active pending, failed, or local-hash chunks.
- Active catalog: `126` products with complete price and reference-price
  coverage.
- Workflow contract: `planned_tool_answer`.
- Prompt budget: `8k`.
- Live response mode: `live_openrouter`.
- Daily attempt count before Sprint 12 live QA: `0`.

## Browser QA

Final non-live results:

- Desktop storefront shell: passed.
- Responsive storefront shell: `4` passed across desktop, tablet, phone, and
  short-phone viewports.
- Complete Chromium storefront suite: `4` passed, `1` intentionally skipped.
- Post-fix storefront shell after redeploy: passed.

The remote storefront shell test initially exhausted its global 30-second
budget after the widget had already returned to the compact state. Sprint 12
raised only that test's timeout to 60 seconds. Sequential reruns proved there
was no close or resize defect.

Final live workflow:

- Playwright result: `1` passed in `27.5s`.
- Session: `chat_sess_SayF6g0NHK7Oo_Sk5R_cmI-u`.
- Turn: `chat_turn_gbTTQX1g3Gx9dNR6-F7h735H`.
- Widget config statuses: `200`.
- Session creation status: `201`.
- Turn stream status: `200`.
- Retry CTA observed at any time: `false`.
- Final assistant message: non-empty.
- Catalog recommendation cards: present.
- Composer after completion: enabled.
- Console errors: `0`.
- Page errors: `0`.
- Widget request failures: `0`.

The live test uses the low-privilege widget token already rendered by Rails. It
does not require a token environment variable and does not serialize the token,
authorization headers, response bodies, or assistant text into reports.

## Defect And Fix

The first concrete catalog workflow reproduced the shopper-visible retry state.
The backend reached sufficient catalog evidence and a terminal final-answer
decision, but OpenAI rejected the `assistant_answer` strict JSON schema before
generation.

Root cause:

- `selected_products.items` declared `external_id` and `sku` properties under
  `additionalProperties: false`.
- The nested object did not include both properties in `required`.
- OpenAI strict structured output validation rejected the schema with HTTP
  `400`, so the final-answer attempt failed and the widget correctly exposed
  its manual retry CTA.

Bounded correction:

- Both identity properties are now required by the strict schema.
- Each property accepts `string` or `null`, preserving the intended
  external-ID-and/or-SKU contract.
- Focused request-builder coverage proves the normalized OpenRouter schema
  contains the nested required list and nullable types.
- The live workflow prompt now requires a concrete in-catalog product, price,
  and rationale.
- The Playwright test requires at least one rendered recommendation card, so a
  clarification-only fast path cannot satisfy the full workflow smoke.

No public API/SSE shape, widget protocol, route order, migration, dependency,
or read-only commerce contract changed.

## Backend Correlation

The successful session completed one turn with `retry_count=0`:

| Step | Attempt | Mode | Route | Status |
| --- | ---: | --- | --- | --- |
| Planner initial plan | 1208 | strict response format | `openrouter/openai/gpt-5.4-nano` | succeeded |
| Native tool orchestration | 1209 | tool call | `openrouter/openai/gpt-5.4-nano` | succeeded |
| Planner evidence review | 1210 | strict response format | `openrouter/openai/gpt-5.4-nano` | succeeded |
| Final answer | 1211 | strict response format | `openrouter/openai/gpt-5.4-nano` | succeeded |

Safe runtime proof:

- Chat attempts: `4` succeeded, `0` failed.
- Strict chat attempts: `3`.
- Strict attempts through `LLM.AttemptRuntime`: `3`.
- Tool-call attempts: `1`.
- Mixed-contract attempts: `0`.
- Route fallbacks and same-route retries: `0`.
- Native tool rounds: `1`.
- Tools: `search_catalog`, `get_product_context`, and `get_live_facts`.
- Candidates found/matched: `5/5`.
- Failed tool results: `0`.
- Final presentation mode: `recommended`.
- Public grounding citations: `1`.
- Unsupported product answers: `0`.
- Read-only mutation-claim signal: `false`.
- Input/output tokens: `10,638 / 1,079`.
- Runtime failure summary: empty.

AgentMemory proof:

- Memory context was present.
- Memory derivation and validation strict attempts succeeded through
  `LLM.AttemptRuntime`.
- Local summary work succeeded.
- No AgentMemory attempt failed.

## Safety And Budget

- Final daily OpenRouter attempt count: `12`.
- The count includes the initial clarification-path QA, the failed schema
  reproduction, and the successful post-fix rerun.
- The active successful workflow used `4` provider attempts.
- Sampled post-deploy logs reported:
  - error-level lines: `0`
  - crash indicators: `0`
  - token-like values: `0`
  - authorization-like values: `0`
  - unsafe prompt/transcript/reasoning keys: `0`
  - raw provider body indicators: `0`

This report contains only public IDs, routes, statuses, counts, durations,
token totals, and safe contract metadata. It excludes raw prompts, assistant
answers, transcripts, provider payloads, headers, tokens, credentials, and
hidden reasoning.

## Go/No-Go

**GO for Sprint 13.**

The final staging release is healthy, the real Rails widget completed a
catalog-backed workflow, no retry CTA appeared during the successful cycle,
the final response was grounded and read-only, backend state agreed with the
browser, and there are no unresolved critical or high Sprint 12 issues.
