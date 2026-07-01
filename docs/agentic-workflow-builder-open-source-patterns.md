# Agentic Workflow Builder Open-Source Patterns

Generated: 2026-07-01

This Phase 57 note records the local open-source patterns that should inform
the Agentic Workflow Builder. It is not a dependency decision. The platform
should borrow architecture patterns while keeping the Elixir/Phoenix modular
monolith, tenant and organization boundaries, prompt secrecy, and backend-owned
tool execution.

## Local Repositories

- Langflow: `/home/loldlm/python_projects/langflow`
- LangGraph: `/home/loldlm/python_projects/langgraph`
- Pydantic AI: `/home/loldlm/python_projects/pydantic-ai`

## Summary

| Project | Best fit | Borrow | Do not copy |
| --- | --- | --- | --- |
| Langflow | Builder and product surface | visual graph persistence, node/edge JSON, edge handle validation, flow versions, playground/import/export concepts | arbitrary component execution freedom |
| LangGraph | Runtime semantics | compile-before-run, typed shared state, conditional routing, checkpoint/resume, node policies, tool execution separation | Python runtime model, LangChain coupling, unbounded graph execution |
| Pydantic AI | Typed agent/schema/eval contracts | declarative agent specs, output schema validation, tool metadata/selectors, Mermaid rendering, serialized evaluator discipline | Python-specific abstractions or prompt-body storage in builder MVP |

## Langflow: Builder And Product Surface

Primary local files:

- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/graph/base.py`
- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/edge/base.py`
- `/home/loldlm/python_projects/langflow/src/lfx/src/lfx/graph/vertex/base.py`
- `/home/loldlm/python_projects/langflow/src/backend/base/langflow/services/database/models/flow/model.py`
- `/home/loldlm/python_projects/langflow/src/backend/base/langflow/services/database/models/flow_version/model.py`

### Patterns To Borrow

Persist graph source as structured data.

- Langflow persists flow `data` as JSON and validates that flow data contains
  `nodes` and `edges`.
- The workflow builder should persist Mermaid source, sidecar JSON, and compiled
  workflow JSON separately, but should preserve the same core idea: graph source
  is structured and versionable.

Validate edges before execution.

- Langflow edge code validates source and target handles and checks compatible
  types.
- The workflow builder compiler should validate that edge predicates reference
  valid schema fields, downstream mappings consume valid upstream fields, and
  loop edges have explicit caps.

Version graph definitions.

- Langflow has a `flow_version` table with `flow_id`, `version_number`, JSON
  `data`, descriptions, timestamps, and uniqueness constraints.
- The workflow builder should treat workflow versions as immutable snapshots and
  make activation point to a version, not mutable graph content.

Keep a playground/simulation concept.

- Langflow's graph and API surface support running flows from stored graph
  definitions.
- The workflow builder should provide fake-provider simulation and safe trace
  overlays before live activation.

### Patterns To Avoid

Do not copy arbitrary component execution.

This platform must not let workflow authors execute arbitrary backend code from
graph nodes. Nodes must compile to known agent attempts, known backend
operations, known policy types, and known tool grants.

Do not rely on graph visibility for security.

Tenant and organization authorization must stay server-enforced in contexts,
queries, jobs, runtime operations, and audit paths.

## LangGraph: Runtime Semantics

Primary local files:

- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/graph/state.py`
- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/pregel/main.py`
- `/home/loldlm/python_projects/langgraph/libs/langgraph/langgraph/types.py`
- `/home/loldlm/python_projects/langgraph/libs/prebuilt/langgraph/prebuilt/tool_node.py`
- `/home/loldlm/python_projects/langgraph/libs/prebuilt/langgraph/prebuilt/tool_validator.py`

### Patterns To Borrow

Compile before execution.

- LangGraph's `StateGraph` builder is not the executable graph; it must be
  compiled before use.
- The workflow builder should follow the same boundary: Mermaid plus sidecar is
  authoring source, while compiled workflow JSON is the execution artifact.

Use typed shared workflow state.

- LangGraph state graphs make shared state explicit and typed.
- The Elixir runtime already has `WorkflowState`; the builder should generalize
  that idea into compiled workflow state with explicit counters, stages,
  selected edges, and terminal conditions.

Treat conditional routing as a first-class graph concern.

- LangGraph supports conditional routing and branches.
- The workflow builder should compile schema-driven edge predicates from JSON
  agent outputs, not rely on prompt prose or hidden provider state.

Keep checkpoint/resume concepts.

- LangGraph types include checkpoint and task payload concepts for durable
  execution and debugging.
- This platform should keep safe workflow-step metadata, trace IDs, retry
  indexes, selected edge IDs, and workflow-state snapshots so failed turns can
  be diagnosed or resumed without raw prompts or provider payloads.

Separate model tool calls from tool execution.

- LangGraph's `ToolNode` executes tools as a distinct node, and
  `ValidationNode` validates tool calls without necessarily executing them.
- The workflow builder should keep `tools` agents as LLM attempts that propose
  tool calls, then run backend-owned validation and execution as operation
  nodes.

### Patterns To Avoid

Do not import LangGraph's runtime model into Phoenix.

The Elixir app should express these semantics through contexts, schemas,
changesets, domain modules, Oban workers when durable external work is needed,
and existing LLM attempt runtime modules.

Do not allow graph state to become a raw transcript or provider payload store.

Compiled workflow state must stay bounded, structured, and redacted.

## Pydantic AI: Agent Contract, Schemas, Tools, And Evals

Primary local files:

- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/agent/spec.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/_output.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_ai_slim/pydantic_ai/tools.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_graph/pydantic_graph/graph_builder.py`
- `/home/loldlm/python_projects/pydantic-ai/pydantic_evals/pydantic_evals/evaluators/_base.py`

### Patterns To Borrow

Represent agents declaratively.

- Pydantic AI `AgentSpec` supports YAML/JSON/dict agent specs with model,
  name, instructions, output schema, model settings, retries, metadata, and
  capabilities.
- The workflow builder should model each agent as a typed LLM attempt with
  metadata refs, output schema refs, tool grants, route policy, retry policy,
  and audit projection.

Validate structured outputs with hooks and explicit failure paths.

- Pydantic AI output processing separates validation and processing, and wraps
  validation failures for retry paths.
- The workflow builder should validate `json` agent outputs before edge
  routing, classify parse/schema/refusal/incomplete failures, and consume retry
  budgets explicitly.

Use tool definitions, selectors, and metadata.

- Pydantic AI tools include argument validators, prepare functions, selectors,
  and metadata-based selection concepts.
- The workflow builder should use backend-owned tool grants with explicit
  selection by name/metadata, side-effect class, approval policy, and validation
  before execution.

Support Mermaid rendering from typed graph concepts.

- Pydantic Graph has graph builder and Mermaid rendering concepts.
- The workflow builder should support rendering Mermaid from compiled workflow
  JSON so the diagram remains close to the executable contract.

Serialize eval definitions.

- Pydantic Evals evaluators serialize to specs.
- The workflow builder should make eval gates versioned and serializable so old
  and new workflow versions can be compared across graph, schema, prompt,
  retrieval, route, and tool changes.

### Patterns To Avoid

Do not make prompt text the builder's primary editable unit in MVP.

Pydantic AI agent specs can contain instructions. This platform's MVP should use
prompt refs, versions, and hashes only. Prompt-body editing needs a separate
protected admin plan.

Do not let declarative specs bypass server authorization.

Every workflow spec must compile through server-owned validation and execute
only through tenant/org-scoped contexts.

## Translation To Agentic Assistant Platform VE

### Builder Source

Borrow from Langflow and Pydantic Graph:

- visual graph source
- structured node and edge metadata
- import/export artifacts
- render graph from compiled contract

Local target:

- Mermaid graph in `docs/diagrams/agentic-workflow-builder/`
- sidecar JSON in `docs/fixtures/agentic-workflow-builder/`
- future persisted workflow source bundle

### Compiler

Borrow from LangGraph:

- authoring graph is not executable
- compile before run
- validate state, nodes, edges, and conditions

Local target:

- compile Mermaid plus sidecar JSON into compiled workflow JSON
- return field-addressable validation errors
- reject unknown node kinds, unknown tools, invalid schema predicates, missing
  loop caps, and unsafe visibility

### Runtime

Borrow from LangGraph:

- typed state
- selected edge tracking
- checkpoint/resume concepts
- tool validation and execution separation

Local target:

- generalize current `WorkflowState`
- keep `LLM.AttemptRuntime` as the LLM execution boundary
- keep tool execution backend-owned
- store only safe workflow-step metadata

### Agent Contract

Borrow from Pydantic AI:

- declarative LLM attempt definitions
- output schema refs
- tool metadata/selectors
- retries and model settings as explicit metadata

Local target:

- `Agent = one LLM attempt definition`
- mandatory type: `text`, `json`, or `tools`
- custom names are workflow-local identifiers
- prompt refs stay metadata-only for MVP

### Versioning And Evals

Borrow from Langflow and Pydantic Evals:

- graph version snapshots
- serializable evaluator specs
- compare versions before rollout

Local target:

- immutable workflow versions
- owner/surface assignments to versions
- eval gate before activation
- rollback through assignment to previous version

## Phase Guidance

### Phase 58

Use this note to define:

- exact Mermaid subset
- sidecar JSON schema
- compiled workflow JSON schema
- validation error shape
- render and round-trip rules

### Phase 59

Use Langflow's versioning lesson, but enforce platform ownership:

- tenant and organization workflow definitions
- immutable workflow versions
- active assignments by owner and assistant surface
- database constraints for owner scope and version uniqueness

### Phase 60

Use Pydantic AI's structured-output lesson:

- custom JSON schemas
- strict validation
- schema-driven routing
- retryable and terminal schema failure taxonomy

### Phase 61

Use LangGraph's runtime lesson:

- compiled contract execution
- explicit state
- conditional edges
- loop caps
- checkpoint-like safe workflow-step metadata

### Phase 62

Use LangGraph and Pydantic AI tool lessons:

- model tool calls are not tool execution
- validate before execution
- classify side effects
- require approvals for high-impact tools

## Non-Negotiable Local Invariants

- Tenant and organization scoping stays server-enforced.
- Organization retrieval uses explicit knowledge scopes only.
- Prompt bodies are not MVP builder content.
- Tool execution remains backend-owned.
- Side-effecting tools require later approval and idempotency plans.
- Audit metadata excludes raw prompts, raw customer messages, raw provider
  payloads, raw tool payloads, credentials, authorization headers, and hidden
  reasoning.
- Open-source projects are references, not runtime dependencies for this
  feature.
