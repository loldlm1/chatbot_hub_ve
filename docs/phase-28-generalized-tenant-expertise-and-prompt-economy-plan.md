# Phase 28: Generalized Tenant Expertise And Prompt Economy

**Generated**: 2026-05-20
**Estimated Complexity**: High
**Status**: Planned

## Overview

Phase 28 improves tenant assistant expertise before the broader Phase 29
conversation-quality corpus. The current expertise surface works technically,
but it nudges operators toward narrow product terms such as `calibre`,
`amperaje`, or `rosca`. Those terms are useful when they appear in catalog
documents, product chunks, and RAG grounding, but they are a weak foundation for
store-wide assistant expertise when a tenant sells a broad range of products.

The target design is a general niche operating model:

- Global system prompt owns invariant rules: truthfulness, read-only behavior,
  no invented facts, structured output, safety, and grounding.
- Tenant expertise owns broad store-specific decision guidance: who buys here,
  what jobs they are trying to complete, which selection dimensions matter, when
  to ask a clarification, how to handle local/regional language, and what niche
  claims to avoid.
- RAG/catalog owns exact product facts: product names, SKUs, categories, brands,
  technical terms, prices, stock, reference currency, exchange rates, and
  compatibility details present in the store data.
- Chat memory owns session continuity: current project, prior constraints,
  products discussed, rejected options, and unresolved questions.
- Server tools own fresh lookups: product search, selected product enrichment,
  and live facts.

This phase should improve answer quality without blindly increasing token cost.
It should preserve existing tenant data and audit history while renaming the
assistant-profile database fields to the cleaner domain model. The schema rename
is now part of Phase 28 because keeping old storage names such as
`preferred_terms` would keep pulling the admin and prompt compiler back toward
keyword stuffing.
Success must be measured with a before/after prompt-size baseline and bounded
widget-turn QA, not only by better admin copy.

## Prerequisites

- Phase 27 is complete and archived.
- Existing tenant expertise profiles continue to load and save.
- A reversible Ecto migration renames existing profile columns without dropping
  tenant data.
- The live chat path remains `planner -> server tools -> answer` for staging QA.
- Capture the current staging/admin expertise output and prompt-size estimate
  before changing compiler behavior.
- No cart, checkout, order mutation, product mutation, or support handoff
  behavior is added.
- No raw customer messages, raw prompts, hidden reasoning, provider payloads, or
  secrets are rendered in admin or widget surfaces.

## Success Metrics And Non-Goals

- **Prompt economy**: planner expertise stays within the existing 1,000
  character budget, final-answer expertise stays within the existing 1,800
  character budget, and the staging before/after delta is recorded. A prompt-size
  increase is acceptable when it improves chatbot quality, but it must be
  intentional, bounded, justified by QA, and still inside the configured hard
  prompt caps.
- **Profile quality**: a broad niche profile should guide at least discovery,
  comparison, compatibility, typo-tolerant language, and missing-detail cases
  without requiring long product keyword lists.
- **Safety**: tenant expertise never repeats or overrides global invariant
  rules, read-only e-commerce policy, tenant scoping, grounding, credential
  handling, or provider behavior.
- **Admin UX**: admin field labels remain in English. The compiled expertise
  layer sent to the LLM remains Spanish Markdown, matching the rest of the
  system prompt stack. Operators can see which prompt layer receives each field,
  how much each expertise layer costs, and why long product dictionaries are a
  poor fit for this section.
- **Non-goals**: catalog chunking changes, retrieval algorithm changes,
  provider/model tuning, broad Phase 29 corpus work, cart, checkout, order
  mutation, product mutation, and support handoff.

## Recommended Expertise Shape

Rename the persisted fields so the database, context code, admin UI, and prompt
compiler all point at the same model:

| Current storage | New DB field | Admin label | Spanish prompt heading | Prompt role |
| --- | --- | --- | --- | --- |
| `niche` | `store_domain` | Store domain | `Dominio` | One short niche label, such as `Ferreteria y mejoras del hogar`. |
| `target_customers` | `customer_segments` | Customer segments | `Clientes` | Broad buyer groups and experience levels. |
| `customer_intents` | `jobs_to_be_done` | Jobs to be done | `Trabajos frecuentes` | The main outcomes customers try to achieve. |
| `preferred_terms` | `language_guidance` | Language guidance | `Lenguaje del cliente` | Regional wording, synonym tolerance, typo handling, and how to treat incomplete technical terms. |
| `selection_heuristics` | `selection_dimensions` | Selection dimensions | `Dimensiones de seleccion` | What dimensions usually matter for choosing safely. |
| `clarification_questions` | `disambiguation_policy` | Disambiguation policy | `Politica de desambiguacion` | When to ask and what missing detail matters; not canned questions to repeat. |
| `claims_to_avoid` | `niche_boundaries` | Niche boundaries | `Limites del nicho` | Store-specific unsupported claims or unsafe assumptions to avoid. |
| `notes` | `operator_notes` | Operator notes | not compiled by default | Internal admin notes; keep out of runtime prompts unless redundancy research identifies a compact, tenant-specific use. |

Do not add a generic `response_style` field in Phase 28. The final-answer
contract already owns assistant tone and visible formatting under
`# Voz Del Asistente`; duplicating it in tenant expertise would waste tokens and
create prompt conflicts. A future field can be considered only for truly
tenant-specific local style guidance that is not already covered globally.

### Good Hardware Example

- Store domain: `Ferreteria y mejoras del hogar`
- Customer segments: `hogares`, `contratistas`, `mantenimiento`
- Jobs to be done: `reparar fugas`, `instalar o fijar objetos`, `pintar y preparar superficies`, `mantenimiento electrico basico`
- Language guidance: `tolerar errores ortograficos y venezolanismos; interpretar lavaplato/lavamanos/poceta por contexto`
- Selection dimensions: `uso interior/exterior`, `material de la superficie`, `compatibilidad`, `medida`, `seguridad`, `presupuesto`
- Disambiguation policy: `preguntar solo cuando falte una dimension que cambie la recomendacion; si hay alternativa segura, ofrecerla con el dato que debe confirmar`
- Niche boundaries: `no inferir compatibilidad electrica, presion, carga, medida exacta o uso en instalaciones de riesgo sin evidencia`

This is more useful than listing many individual terms because it tells the
planner how to reason across plumbing, painting, electrical, tools, cleaning,
and construction categories without bloating the prompt.

Expected compiled final-answer expertise should stay Spanish Markdown even
though the admin labels remain English:

```markdown
# Contexto Experto Del Tenant
- Dominio: Ferreteria y herramientas
- Clientes: hogares con poca experiencia tecnica; contratistas; personal de mantenimiento
- Trabajos frecuentes: reparar fugas; fijar o instalar objetos; pintar o preparar superficies; elegir herramientas o consumibles compatibles
- Lenguaje del cliente: tolerar errores ortograficos y venezolanismos; interpretar terminos tecnicos incompletos como posibles datos de compatibilidad
- Dimensiones de seleccion: medida; material; compatibilidad; uso interior/exterior; voltaje o amperaje cuando aplique; presion o carga cuando aplique; frecuencia de uso
- Politica de desambiguacion: preguntar solo cuando el dato faltante cambie la recomendacion; si hay alternativa segura, mostrarla con el dato que falta confirmar
- Limites del nicho: no inferir compatibilidad electrica, presion, carga, medida exacta o uso en instalaciones de riesgo sin evidencia

- Usa este contexto solo para decidir como ayudar dentro de este nicho.
- No reemplaza las reglas generales, el catalogo, la memoria ni los hechos en vivo.
```

The prompt compiler should not include `operator_notes` by default. It also
should not repeat global stock, price, policy, formatting, provider, credential,
or read-only rules unless the prompt ownership research finds a precise
tenant-specific reason.

## Sprint 1: Expertise Semantics And Compatibility Mapping

**Goal**: Prove prompt ownership boundaries, rename the persisted expertise
model, and preserve existing tenant data.

**Demo/Validation**:

- Prompt ownership matrix identifies which deterministic prompt owns each rule.
- Assistant-profile migration renames fields without losing existing profiles.
- Admin form labels and helper copy describe the renamed expertise fields.
- Existing profiles still render and save correctly.
- Prompt preview shows the new Spanish Markdown headings from the renamed model.

### Task 1.1: Research deterministic prompt ownership and redundancy boundaries

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Inventory deterministic prompt layers and document what each
  layer owns so tenant expertise does not repeat them. Cover final-answer
  contract, planner contract, summary compaction contract, RAG grounding,
  memory, older-context recall, planner state, and tenant expertise.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Ownership matrix identifies where truthfulness, read-only policy,
    product-card rules, citations, tool selection, memory continuity,
    clarification repetition, language normalization, and live facts belong.
  - Tenant expertise is explicitly limited to store domain, customer segments,
    jobs to be done, customer language, selection dimensions,
    disambiguation policy, and niche boundaries.
  - The matrix explains that product names, SKUs, prices, stock, brands,
    compatibility facts, and technical specs belong in catalog/RAG/live facts.
  - The matrix explains that generic voice, plain-text formatting, no invented
    facts, read-only behavior, provider behavior, and token/credential safety
    stay in global deterministic contracts.
- **Validation**:
  - Documentation review before schema/compiler work.

### Task 1.2: Rename assistant-profile database fields

- **Location**:
  - new migration under `priv/repo/migrations/`
  - `lib/chatbot_hub_ve/tenants/assistant_profile.ex`
  - `lib/chatbot_hub_ve/tenants.ex`
  - `test/chatbot_hub_ve/tenants_test.exs`
- **Description**: Run `mix ecto.gen.migration
  rename_tenant_assistant_profile_fields` and rename existing columns to the
  new model: `store_domain`, `customer_segments`, `jobs_to_be_done`,
  `language_guidance`, `selection_dimensions`, `disambiguation_policy`,
  `niche_boundaries`, and `operator_notes`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Migration uses reversible `rename table(:tenant_assistant_profiles), old:
    to: new` operations where possible.
  - Existing values survive migration and rollback.
  - `AssistantProfile` exposes the new field names and array field list.
  - Context functions remain tenant-scoped and do not accept raw tenant IDs from
    params.
  - Tests prove old fixture data is represented correctly through the new
    schema fields after migration.
- **Validation**:
  - `mix test test/chatbot_hub_ve/tenants_test.exs`

### Task 1.3: Update docs and schema semantics for renamed fields

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `lib/chatbot_hub_ve/tenants/assistant_profile.ex`
- **Description**: Document the operator meaning for each renamed
  assistant-profile field and clarify that exact product terms belong in
  catalog/RAG unless they describe broad regional language handling.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Documentation names the boundary between global prompt, tenant expertise,
    RAG, memory, and tools.
  - Security docs continue to define tenant expertise as bounded structured
    input, not a prompt editor.
  - `AssistantProfile` exposes module documentation or constants that describe
    the new authoring semantics.
  - Old storage names appear only in migration/backward-reference docs, not in
    new admin/compiler code.
- **Validation**:
  - Documentation review.

### Task 1.4: Add safer generalized defaults and examples

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `docs/deployment/staging-runbook.md`
  - tests under `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Replace narrow placeholders such as `calibre, amperaje,
  rosca` with generalized examples that teach operators to enter broad language
  guidance and selection dimensions.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Hardware examples cover the whole niche, not a tiny term list.
  - Admin copy states that product-specific terms should usually live in catalog
    data.
  - Viewer/operator permissions remain unchanged.
- **Validation**:
  - Focused LiveView tests.
  - Admin browser smoke.

### Task 1.5: Capture prompt economy baseline

- **Location**:
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - optional fixture helper in `test/support/fixtures/tenants_fixtures.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a deterministic broad-hardware expertise fixture and
  record current planner/final expertise sizes before compiler changes. Use the
  same estimator that admin preview will show later.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Test fixture includes the narrow screenshot-style profile and the proposed
    generalized hardware profile.
  - Baseline assertions prove disabled/empty profiles emit no expertise layer.
  - Baseline docs explain how to record staging before/after sizes without
    printing raw prompts, customer messages, provider payloads, or secrets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 2: Prompt Compiler And Token Economy

**Goal**: Make planner and final-answer expertise compact, deterministic, and
less redundant.

**Demo/Validation**:

- Effective prompt preview shows shorter, better-structured expertise layers.
- Token estimate for expertise is recorded against the baseline; increases are
  allowed only when bounded and justified by QA behavior.

### Task 2.1: Compile expertise into explicit Markdown sections

- **Location**:
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/context_estimator.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - optional `test/chatbot_hub_ve/chat/tenant_expertise_test.exs`
- **Description**: Update `TenantExpertise.compile/2` and
  `compile_for_planner/2` so the LLM sees generalized section names:
  `Dominio`, `Clientes`, `Trabajos frecuentes`, `Lenguaje del cliente`,
  `Dimensiones de seleccion`, `Politica de desambiguacion`, and
  `Limites del nicho`. Replace whole-string slicing with deterministic
  line-aware budget trimming so Markdown is not cut mid-field. Keep the expert
  system prompt as plain Markdown-compatible text, not JSON/XML/custom markup,
  so it remains easy to preview and audit.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Output remains bounded by existing character budgets or smaller.
  - Output remains Markdown-compatible: headings, short bullets, and plain text
    only.
  - Trimming preserves complete section lines and omits lower-priority fields
    when the budget is exhausted.
  - Planner context includes only store domain, jobs, language guidance,
    selection dimensions, and disambiguation policy unless tests prove another
    field helps intent interpretation.
  - Planner context excludes `operator_notes` and any final-answer-only guidance
    unless it materially helps intent interpretation.
  - Final-answer expertise does not repeat global truthfulness, read-only, or
    no-invented-facts rules.
  - Empty fields are omitted cleanly.
  - Context estimation uses the same compiled final-answer expertise text as the
    runtime prompt path.
- **Validation**:
  - Prompt-builder tests.
  - Tenant-expertise unit tests if a dedicated compiler test module is added.
  - Effective prompt preview visual check.

### Task 2.2: Add prompt-size audit for expertise

- **Location**:
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Surface a compact estimated token/character count for planner
  and final-answer expertise in the admin preview so operators see the cost of
  verbose profiles. Prefer a small preview struct, such as `content`,
  `character_count`, `token_estimate`, `character_budget`, and `truncated?`, so
  runtime prompts, admin preview, and tests do not duplicate counting logic.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Admin preview shows planner expertise size and final-answer expertise size.
  - Preview explicitly shows whether either layer was trimmed.
  - Counts are estimates only and do not require provider calls.
  - Counts use `ChatbotHubVe.LLM.PromptBudget.estimate_tokens/1` or the same
    project estimator used elsewhere.
  - No raw dynamic transcript content appears in the preview.
- **Validation**:
  - Focused admin LiveView tests.

### Task 2.3: Add advisory profile-quality warnings

- **Location**:
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add non-blocking warnings for profiles that look like keyword
  stuffing or global-rule repetition. These warnings should guide operators
  without rejecting valid regional vocabulary or technical terminology. Warnings
  are admin-preview diagnostics only; they are not appended to the LLM prompt.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Warnings trigger for patterns such as many short one-word entries in
    language guidance, very long repeated terms, exact product/SKU/price/stock
    facts in expertise fields, and obvious global-rule copies outside
    `niche_boundaries`, such as `no inventar precios`.
  - Warning copy explains the likely fix, for example: move product facts to
    catalog/RAG, move live facts to tools, rewrite keyword lists as language
    tolerance, or remove duplicated global rules.
  - Warnings do not include raw customer messages, dynamic prompt content, or
    provider payloads because they inspect only structured profile fields.
  - Saves remain allowed; audit metadata stores at most warning counts or stable
    warning codes, never the raw guidance text.
  - Disabled/empty profiles produce no warning noise.
- **Validation**:
  - Focused compiler/preview tests.
  - Focused admin LiveView tests.

## Sprint 3: Admin Authoring UX And Niche Examples

**Goal**: Make it easier for operators to author broad expertise profiles that
improve answers without bloating prompts.

**Demo/Validation**:

- Admin tenant page offers clear field labels, helper text, and example profile
  snippets.
- Hardware profile can be rewritten from narrow terms to broad guidance.

### Task 3.1: Improve assistant expertise admin layout

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - any existing admin component helpers if useful.
- **Description**: Relabel the form fields and add concise helper text near the
  fields. Keep the form dense and admin-appropriate; avoid a marketing-style
  layout.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Labels communicate generalized semantics:
    `Store domain`, `Customer segments`, `Jobs to be done`,
    `Language guidance`, `Selection dimensions`,
    `Disambiguation policy`, `Niche boundaries`, and `Operator notes`.
  - Operator notes are visually secondary.
  - Helper text tells operators where exact product names, SKUs, prices, stock,
    compatibility facts, and technical specs belong instead.
  - Warning and prompt-size UI stays compact, keyboard reachable, and readable
    on desktop and narrow admin viewports.
  - Save behavior remains unchanged for operators, while audit metadata is
    updated to safe content-free counts using the renamed field semantics.
- **Validation**:
  - Focused LiveView tests.
  - Compact browser admin smoke on desktop and one narrow viewport.

### Task 3.2: Add niche profile examples

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
  - optionally a small admin help panel if it stays compact.
- **Description**: Provide examples for:
  - Hardware/home improvement.
  - Grocery/market.
  - Electronics.
  - Baby/kids.
  - Beauty/personal care.
  - Automotive parts.
  - General marketplace.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Examples avoid repeating global safety rules.
  - Examples do not list long product keyword dictionaries.
  - Examples include what belongs in RAG instead.
- **Validation**:
  - Documentation review.

## Sprint 4: Staging Migration, QA, And Phase 29 Handoff

**Goal**: Validate the generalized expertise model on staging and leave Phase 29
ready for broad corpus evaluation.

**Demo/Validation**:

- Staging tenant expertise is rewritten to the generalized hardware profile.
- One live widget-turn QA confirms answers remain grounded and useful.

### Task 4.1: Rewrite staging tenant expertise safely

- **Location**:
  - Staging admin or release eval command.
  - `docs/deployment/staging-runbook.md`
- **Description**: Update the staging tenant profile to generalized hardware
  guidance and record the before/after prompt-size estimate.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Existing tenant profile remains enabled.
  - Narrow term list is replaced by language guidance and selection dimensions.
  - Prompt-size estimate is recorded before and after. Increases are allowed
    when bounded and justified by better QA behavior.
- **Validation**:
  - Admin prompt preview.
  - Read-only DB/admin audit check.

### Task 4.2: Run bounded live widget-turn QA

- **Location**:
  - Existing widget-turn QA harness or release eval command.
  - Admin chat session/turn audit pages.
- **Description**: Run one or two live Cerebras widget-turn checks that stress
  broad hardware intent rather than exact product keywords. Cover at least one
  discovery case, one compatibility/missing-detail case, and one typo-heavy or
  regional-language case when provider budget allows.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - The planner interprets broad/typo-heavy Spanish without product-specific
    keyword stuffing.
  - Server tools provide product evidence.
  - Final answer stays grounded, avoids unsupported claims, and selects cards
    aligned with answer text.
  - Token cost and source-token estimates are logged as aggregate counts only.
  - QA output does not print full prompts, assistant text, customer text, keys,
    or provider payloads.
- **Validation**:
  - Live widget-turn QA respecting provider pacing.
  - Admin audit browser smoke.

### Task 4.3: Prepare Phase 29 corpus criteria

- **Location**:
  - `docs/next-integration-roadmap.md`
  - future `docs/phase-29-...-plan.md` when Phase 29 starts.
- **Description**: Record what Phase 29 should evaluate now that expertise has
  clearer semantics: generalized niche fit, language tolerance, clarification
  quality, product grounding, card alignment, token cost, and repeated-question
  rate.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Phase 29 scope references generalized expertise as a prerequisite.
  - No broad corpus work is started inside Phase 28.
- **Validation**:
  - Roadmap review.

## Sprint 5: Widget Runtime QA And Audit Clarity

**Goal**: Fold the manual Phase 28 widget QA findings into the same audit trail
as the expertise work, so operators can validate the runtime from this single
Sprint 5 section.

**Demo/Validation**:

- Recommended product cards load allowed storefront images or show the designed
  fallback.
- Existing widget chats restore without flashing the empty welcome/prompts
  state.
- Admin audit makes one shopper-visible turn vs internal provider attempts
  obvious.
- Live QA uses durable widget turns only.
- Provider-side assistant throttling is not mislabeled as shopper message spam.

### Task 5.1: Clarify Phase 28 runtime ownership in docs

- **Location**:
  - `docs/phase-28-generalized-tenant-expertise-and-prompt-economy-plan.md`
  - `docs/next-integration-roadmap.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document that `planned_answer` is one visible widget turn
  with internal planner, server-tools, and final-answer phases. Keep this
  follow-up inside Phase 28 for a single audit path.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Roadmap points to this Phase 28 Sprint 5 section for widget runtime QA.
  - Staging runbook checklist includes no broken card images, no empty restore
    flash, and widget-turn-only live QA.
  - Docs do not copy prompts, provider payloads, credentials, widget tokens, or
    full customer transcripts.
- **Validation**:
  - Documentation review.

### Task 5.2: Fix widget product media CSP and fallback

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/widget/frame_controller.ex`
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Allow active tenant storefront origins in the widget iframe
  `img-src` CSP and replace failed product images with the designed fallback
  state.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Active tenant origins are included in `img-src`.
  - Inactive origins are excluded.
  - Product cards never show native broken image icons.
  - Browser QA fails on CSP image violations.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
  - Focused Playwright widget smoke.

### Task 5.3: Add restoring-session widget state

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: When a stored session exists at iframe boot, show a compact
  accessible restoring state until the session snapshot succeeds or misses.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Existing sessions do not flash the default empty welcome/prompts while
    restoring.
  - New sessions still show the welcome/prompts normally.
  - Snapshot failure clears the restoring state and remains recoverable.
  - The restoring state uses `role="status"`.
- **Validation**:
  - Deterministic Playwright restore smoke with a delayed snapshot route.

### Task 5.4: Clarify admin audit labels

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Distinguish visible shopper turns, provider requests,
  workflow phases, and server tools in admin audit surfaces.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Turn audit displays the internal phase path when steps exist.
  - Session audit shows visible turn count separately from provider request
    count.
  - Wording does not imply multiple shopper turns for one user message.
- **Validation**:
  - Focused admin LiveView tests.

### Task 5.5: Keep live QA on widget-turn parity

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `test/mix/tasks/assistant_evaluate_test.exs`
- **Description**: Remove normal direct-response live evaluation paths so
  automated live QA creates the same chat turns, workflow steps, attempts,
  retrieval traces, retry state, and audit records as real storefront chat.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Dry-run summaries report `runner=widget_turn`.
  - Live evaluation uses `start_widget_turn` and `run_widget_turn`.
  - Standard runbooks no longer recommend direct live assistant calls.
- **Validation**:
  - Focused evaluation tests.

### Task 5.6: Clarify provider-rate-limit widget state and retry pacing

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
  - `assets/js/widget_frame.js`
  - `lib/chatbot_hub_ve/llm/provider_pacer.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - relevant controller, JS, provider pacing, admin audit, and browser QA tests
- **Description**: Split local widget request throttling from provider-side
  assistant throttling in shopper copy, header state, retry behavior, and audit
  diagnostics. A provider `429` should read as temporary assistant/provider
  saturation, not as the shopper sending too many widget messages.
- **Dependencies**: Task 5.5 and the 2026-05-20 manual QA finding where the
  third visible turn failed in the planner phase with a Cerebras HTTP `429`.
- **Acceptance Criteria**:
  - Local widget `rate_limited` errors still use shopper-message-limit copy.
  - `assistant_rate_limited` errors use neutral assistant/provider saturation
    copy and do not display the header as fully unavailable when retry is valid.
  - Retry UI respects a server-provided retry delay or conservative cooldown,
    instead of encouraging immediate retry loops.
  - Provider pacing/audit records make the provider, model, workflow phase,
    HTTP status, and cooldown decision visible without exposing prompts,
    customer text, provider payloads, keys, or tokens.
  - Existing failed turns restored from session snapshots keep a retry path with
    the correct public classification.
- **Validation**:
  - Focused widget turn controller tests for local `rate_limited` vs
    `assistant_rate_limited`.
  - Focused widget JS tests or Playwright smoke for header copy, status text,
    retry cooldown, and restored failed turns.
  - Admin audit smoke confirming provider `429` is visible as an internal
    provider attempt failure for one shopper-visible turn.

## Testing Strategy

- Run focused tests while implementing:
  - `mix test test/chatbot_hub_ve/tenants_test.exs` after migration/schema work
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/tenant_expertise_test.exs` if added
  - `mix test test/chatbot_hub_ve/chat/context_estimator_test.exs` if added
  - `mix test test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- Run `mix precommit` before completion.
- For browser-facing admin changes, use `token-efficient-web-qa` to run compact
  Playwright admin smoke against the tenant settings page.
- For staging validation, run one bounded live widget-turn QA and inspect:
  - session audit,
  - turn audit,
  - exact safe prompt manifests,
  - token usage,
  - server tool results,
  - selected product cards.
- For Sprint 5 runtime validation, also run focused Playwright widget smoke
  against staging with a known restored session id and confirm:
  - no iframe CSP image failures,
  - card images load or fall back cleanly,
  - stored sessions show restoring state instead of empty welcome content,
  - planned live widget turns remain auditable.
- For provider-rate-limit validation, force or observe one provider `429` and
  confirm the widget distinguishes local shopper throttling from temporary
  assistant/provider saturation.

## Potential Risks And Gotchas

- **Over-generalizing expertise**: Too little niche guidance may make answers
  generic. Mitigation: selection dimensions and jobs-to-be-done must remain
  concrete enough to guide the planner.
- **Keyword stuffing returns through another field**: Operators may still paste
  long product term dictionaries into language guidance. Mitigation: helper copy
  and preview token estimates should discourage this.
- **Migration risk**: Renaming columns touches schema, forms, prompt compiler,
  fixtures, audit metadata, and docs at once. Mitigation: use reversible column
  renames, keep the change in one focused sprint, and prove existing tenant data
  survives migrate/rollback locally before staging.
- **Prompt bloat**: More helpful labels can add tokens. Mitigation: compile
  short Spanish Markdown sections, omit empty fields, and trim line-by-line
  instead of slicing mid-field.
- **Warnings become too aggressive**: Hardware stores legitimately use short
  technical terms. Mitigation: warnings are advisory, threshold-based, and never
  block saves during Phase 28.
- **Preview/runtime drift**: Admin preview could show counts that differ from
  runtime prompts. Mitigation: route preview, context estimator, planner, and
  final-answer prompts through shared `TenantExpertise` compiler helpers.
- **RAG vs expertise confusion**: Product-specific facts must stay in catalog
  chunks and tools. Mitigation: admin copy and docs explicitly show examples of
  what belongs where.
- **CSP too broad**: Only active tenant origins should be added to widget
  `img-src`. Do not add a global `http:` wildcard.
- **Restore state stuck forever**: The restoring state must clear after success,
  recoverable miss, or error so customers can still start a new chat.
- **Image fallback hiding bad data**: Browser QA should still fail CSP image
  violations; fallback is customer polish, not a replacement for origin
  correctness.
- **Live QA drift**: Direct-response live checks can create misleading audit
  comparisons. Mitigation: keep standard live QA on the durable widget-turn
  path.
- **Provider burst limits exceed local pacing assumptions**: A fixed provider
  minimum gap may still hit upstream request-per-minute or burst limits during
  manual QA. Mitigation: treat upstream `429` as provider saturation, surface
  cooldown metadata, and avoid immediate retry loops.

## Rollback Plan

- Revert admin labels/placeholders and `TenantExpertise` compiler changes.
- Roll back the assistant-profile field rename migration if the schema change
  regresses; because the migration uses column renames, existing profile values
  should move back to the old columns.
- Disable expertise for the staging tenant if live QA regresses.
- Revert Sprint 5 widget asset/CSP/audit changes if runtime QA regresses; Sprint
  5 does not require database migrations.
- Revert Task 5.6 public-copy/retry changes independently if provider-rate-limit
  handling regresses; keep provider diagnostics server-side and redact unsafe
  payloads.
