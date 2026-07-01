# Agentic Workflow Schema Routing Contract

Generated: 2026-07-01

This document is the Phase 60 contract for Agentic Workflow Builder JSON schema
definitions, schema-aware routing, downstream context mappings, and safe
validation reports. It extends the Phase 57 architecture contract, the Phase
58 source-bundle/compiler contract, and the Phase 59 persistence contract.

Phase 60 is an implementation phase for validation only. It does not add the
runtime workflow engine, migrate chat execution to persisted assignments, add
admin builder UI, seed production workflow versions, enforce eval gates, or add
rollout behavior. Phase 61 owns executable workflow runtime.

## Purpose

The builder must support custom strict JSON schemas owned by workflow versions.
Those schemas are not prompt prose. They are contract artifacts that define:

- the shape a `json` agent may return
- which fields may drive graph edges
- which fields may be mapped into downstream agent or operation inputs
- which fields may be projected into safe audit metadata
- how schema failures are reported before activation or runtime execution

The first parity target is the existing storefront `planned_tool_answer`
workflow:

- planner schema: `assistant_turn_plan`
- final-answer schema: `assistant_answer`
- routeable planner field: `turn_action`
- current static sources:
  - `AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0`
  - `AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0`

## Source Of Truth

Sidecar JSON remains authoritative for execution metadata. Mermaid remains a
human-readable topology and audit surface. Compiled workflow JSON remains the
future execution artifact.

Schema routing adds one rule:

Every `json` agent must resolve its `schema_ref` to a safe schema definition
before a workflow version can become `valid`.

The schema definition may be:

- app-managed, such as the current planner and final-answer response formats
- workflow-owned, stored inside the immutable workflow-version source bundle

Prompt bodies, raw messages, provider payloads, tool payloads, credentials,
tokens, token digests, authorization headers, and hidden reasoning must not be
stored in schema definitions, schema refs, validation reports, workflow-version
metadata, logs, LiveView assigns, or browser payloads.

## Phase 60 Boundary

Phase 60 validates schema and routing contracts only.

In scope:

- schema definition normalization
- schema ref resolution
- schema hash computation
- schema output validation wrapper
- schema-aware edge predicate validation
- downstream context mapping validation
- safe validation report generation
- workflow-version persistence integration through a new explicit validation
  API

Out of scope:

- executable workflow runtime
- chat runtime migration to persisted workflow assignments
- production bootstrap or seed activation
- admin upload, preview, diff, activation, and rollback UI
- eval gates
- rollout and canary behavior
- side-effecting tools
- prompt-body editing or prompt-body storage

## JSON Schema Dialect And MVP Subset

Phase 58 selected JSON Schema Draft 2020-12. Phase 60 keeps that dialect.

The implementation should use
`AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator` as the local
wrapper around the selected validator. Phase 60 Sprint 2 accepted `jsv` as the
validator dependency after confirming it compiled locally and supported the
required API surface. As of 2026-07-01, Hex package metadata reports `jsv`
latest version `0.20.0`, updated 2026-06-26, and HexDocs document
`JSV.build/2`, `JSV.validate/3`, `JSV.normalize_error/1`, and Draft 2020-12 as
the default meta-schema when no `$schema` is specified.

The wrapper must remain the only app-facing integration point for JSV so later
phases can adjust validator options, error normalization, or dependency choice
without touching workflow compiler, persistence, or admin UI code.

The Phase 60 MVP schema subset is:

- object roots
- `required`
- `properties`
- `additionalProperties`
- `type`
- string, integer, number, boolean, null, array, and object values
- array `items`
- `enum`
- `const`
- `minLength`
- `maxLength`
- `minItems`
- `maxItems`
- nested objects

Unsupported JSON Schema keywords in workflow-owned schemas must fail closed
with `unsupported_schema_keyword`. The implementation must not silently accept
or ignore unsupported keywords.

## Schema Definition Contract

A normalized schema definition should include:

- `name`: stable schema name, for example `assistant_turn_plan`
- `version`: safe workflow or app-managed version label
- `source`: `app_managed` or `workflow_owned`
- `source_ref`: safe module/function ref or workflow artifact ref
- `dialect`: `https://json-schema.org/draft/2020-12/schema`
- `strict`: boolean
- `hash`: deterministic SHA-256 over canonical schema JSON
- `schema`: JSON Schema object
- `routeable_fields`: safe list of schema field paths that may drive edges
- `audit_projection`: safe projection name or field allowlist

Schema bodies may contain descriptions because model providers and authors
need human-readable contracts. Descriptions are still operational content, so
they must be bounded and must not contain prompt bodies, raw transcripts,
credentials, tokens, provider payloads, tool payloads, or hidden reasoning.

## Current Schema Inventory

### `assistant_turn_plan`

Source:
`AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0`

Envelope:

- `type`: `json_schema`
- `json_schema.name`: `assistant_turn_plan`
- `json_schema.strict`: `true`

Required fields:

- `turn_action`
- `catalog_intent`
- `normalized_query`
- `current_intent`
- `follow_up_reference`
- `context_layers_used`
- `answer_text`
- `tool_objective`
- `evidence_gap`
- `capability_gap_category`
- `planner_stage_echo`
- `tool_activity_text`
- `evidence_judgement`
- `query_revision`
- `evidence_fit_reason`

Known enums:

- `turn_action`:
  - `answer_now`
  - `needs_clarification`
  - `tool_assessment`
  - `final_answer`
  - `capability_gap`
- `catalog_intent`:
  - `none`
  - `product_discovery`
  - `product_recommendation`
  - `product_comparison`
  - `availability_check`
  - `follow_up`
  - `policy_or_store_question`
  - `other`
- `evidence_gap`:
  - `none`
  - `catalog_needed`
  - `price_or_stock_needed`
  - `compatibility_needed`
  - `policy_needed`
  - `weak_evidence`
  - `round_limit_reached`
- `capability_gap_category`:
  - `none`
  - `mutable_commerce`
  - `read_only_volatile_facts`
  - `security_boundary`
  - `other`
- `planner_stage_echo`:
  - `initial_plan`
  - `evidence_review`
  - `terminal_decision`
- `evidence_judgement`:
  - `not_applicable`
  - `answer_ready`
  - `query_too_broad`
  - `query_mismatch`
  - `weak_match`
  - `needs_refinement`
  - `needs_clarification`
  - `insufficient`
  - `round_limit_reached`
- `query_revision.reason`:
  - `none`
  - `more_specific_user_intent`
  - `remove_wrong_category`
  - `add_missing_constraint`
  - `use_product_synonym`
  - `correct_surface_or_use_case`

Routeable fields for Phase 60:

- `turn_action`
- `evidence_gap`
- `capability_gap_category`
- `planner_stage_echo`
- `evidence_judgement`
- `query_revision.reason`

The current bespoke semantic validator remains authoritative for runtime
planner behavior until Phase 61 or Phase 67 proves parity.

### `assistant_answer`

Source:
`AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0`

Envelope:

- `type`: `json_schema`
- `json_schema.name`: `assistant_answer`
- `json_schema.strict`: `true`

Required fields:

- `answer_text`
- `card_mode`
- `selected_products`

Known enums:

- `card_mode`:
  - `none`
  - `related`
  - `recommended`

Nested selected product fields:

- `selected_products[].external_id`: string or null
- `selected_products[].sku`: string or null

Routeable fields for Phase 60:

- none by default

The current final-answer normalizer and grounding checks remain authoritative
for runtime behavior until Phase 61 or Phase 67 proves parity.

## Schema Hashing

Phase 60 should replace Phase 58 placeholder hashes for schema definitions.

Hash rules:

- Use canonical JSON with deterministic map key ordering.
- Hash only the normalized schema definition fields that are part of the safe
  schema contract.
- Exclude prompt bodies, raw messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, and hidden
  reasoning.
- Store hashes as safe hex strings or a clearly documented hash envelope.
- Detect old placeholder values and report `placeholder_hash_accepted` as an
  info or warning only where the compatibility path intentionally accepts them.

## Edge Predicate Contract

Compiled workflow conditions must be structured objects, not arbitrary
expression strings.

Allowed operators:

- `eq`
- `neq`
- `in`
- `not_in`
- `gt`
- `gte`
- `lt`
- `lte`
- `exists`
- boolean groups: `all`, `any`

Predicate validation must resolve:

- the source node
- the producer kind, such as `json` agent output or workflow state
- the schema definition when the source is JSON-agent output
- the field path inside that schema
- the operator allowed for that field type
- the comparison value allowed by enum, const, type, or bounds

Invalid predicates must fail closed with safe validation issues:

- `unknown_predicate_path`
- `invalid_predicate_operator`
- `invalid_predicate_value`
- `invalid_edge_predicate`

Predicate results may route workflow control flow only. They must not grant
private data access, tool grants, side effects, admin authority, or tenant or
organization scope.

## Downstream Context Mapping Contract

Downstream mappings make producer-to-consumer data flow explicit before runtime
execution exists.

A mapping should declare:

- `id`: stable mapping identifier
- producer node ID
- producer path
- consumer node ID
- consumer input name
- expected type
- whether the mapping is required
- safe audit projection behavior

Mappings may reference:

- JSON-agent output fields that exist in the producer schema
- workflow-state fields defined by the compiled workflow contract
- operation outputs explicitly modeled as safe metadata
- context-policy outputs explicitly modeled as safe metadata

Mappings must not pass or imply:

- raw prompts
- raw customer messages
- raw provider payloads
- raw tool payloads
- credentials
- tokens or token digests
- authorization headers
- hidden reasoning
- authority to execute a tool or side effect

Invalid mappings must fail closed with `invalid_context_mapping` or
`unsafe_schema_metadata`, depending on the failure.

Phase 60 canonical examples use metadata-only mappings such as:

- `planner_initial.output.tool_objective` to `tool_orchestrator.tool_objective`
- `planner_initial.output.normalized_query` to
  `tool_orchestrator.normalized_query`
- `execute_tools.output.safe_tool_metadata` to `final_answer.tool_evidence`
- planner `evidence_gap` and `turn_action` fields to final-answer context

These mappings describe data flow only. They do not grant tool access,
authorize retrieval, expand tenant or organization scope, or pass raw prompt,
message, provider, or tool payload content.

## Parse And Validation Failure Taxonomy

Phase 60 should normalize failures into safe validation-report issues and, in
later runtime phases, safe attempt metadata.

Required categories:

- provider refusal
- incomplete response
- invalid JSON
- invalid JSON root
- invalid shape
- missing required fields
- additional properties
- enum mismatch
- type mismatch
- schema ref not found
- schema ref conflict
- schema hash mismatch
- unsupported schema keyword
- invalid output projection

Phase 60 test coverage maps those categories to safe issue codes:

- provider refusal: `provider_refusal`
- incomplete response: `incomplete_response`
- invalid JSON parse failure: `invalid_json`
- invalid JSON root: `invalid_json_root`
- invalid shape or wrong field type: `invalid_shape` or `type_mismatch`
- missing required fields: `missing_required_fields`
- enum mismatch, including invalid `turn_action`: `enum_mismatch`

Reports may include safe JSON Pointer paths, node IDs, edge IDs, schema refs,
field names, issue codes, and concise hints. Reports must not include rejected
raw model output, prompt bodies, customer text, provider payloads, tool
payloads, credentials, tokens, authorization headers, or hidden reasoning.

## Validation Report Issue Codes

Phase 60 extends the Phase 58 validation-report taxonomy with:

- `invalid_schema_definition`
- `unsupported_schema_keyword`
- `schema_hash_mismatch`
- `invalid_output_projection`
- `invalid_predicate_operator`
- `invalid_predicate_value`
- `invalid_context_mapping`
- `schema_parse_failure`
- `schema_ref_conflict`
- `schema_ref_not_found`
- `unsafe_schema_metadata`

Existing Phase 58 issue codes remain valid.

## Persistence Integration

Phase 60 should add an explicit context API, such as
`AgenticAssistantPlatformVe.AgenticWorkflows.validate_and_create_version/3`.

The API should:

- accept trusted owner scope and workflow arguments
- validate source-bundle, schema refs, edge predicates, context mappings, and
  safe artifact metadata
- compute schema refs and hashes
- create a `valid` workflow version when validation succeeds
- optionally persist an `invalid` workflow version with a safe validation
  report when validation fails and the caller requests persistence
- preserve Phase 59 owner-scope checks
- keep existing low-level `create_version/3` compatible for existing tests and
  internal callers

Activation must continue to require `validation_status = 'valid'`.

## Phase 61 Handoff

Phase 61 can execute compiled workflow contracts only after Phase 60 proves:

- schema definitions can be normalized and hashed
- JSON-agent outputs can be validated through a local wrapper
- schema refs are safe and persisted on workflow versions
- edge predicates are schema-aware and fail closed
- downstream context mappings are explicit and validated
- validation reports are safe enough for admin UI, APIs, and runtime compiler
  diagnostics
- current `planned_tool_answer` runtime behavior remains unchanged
