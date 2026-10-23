# Agent execution and lifecycle

## Current execution boundary

The built-in storefront assistant uses BeamWeaver 1.0.0 and the project
`AgentRuntime.Inference.AdmittedModel` bridge to ReqLLM 1.29.0. Chat sessions,
messages, durable turns, widget JSON/SSE and origin/token checks retain their
existing entrypoints. The legacy planner, provider stack, workflow compiler,
Mermaid builder, assignment controls, old model probes and exports are retired.
There is no editable graph or implicit fallback runtime.

`AgentRuntime.Limits.enabled?/0` is the server kill switch and defaults to false.
The storefront profile is immutable application code with a versioned digest.
The admin profile returns unavailable until native Spree delegation, tools and
approvals are implemented in their owning increments. A connected account or
model listing does not authorize inference: the exact connection, credential
version, profile/model/reasoning selection and completed proof must match.
Live OAuth inference remains unverified and disabled pending eligible account
proof. Local synthetic tests never establish commercial access or model support.

## Durable ownership and scheduling

PostgreSQL stores scoped runs, events, leases, checkpoints, tool charges and
provider dispatches. Oban executes/reclaims work; ETS is only a cheap local gate.
A run has exactly one tenant or organization owner. Organization retrieval
membership does not provide a tenant's credentials, admission or allowance.
Each execution reloads active scope/session/knowledge bindings and its fence.
Late workers cannot publish, checkpoint, promote memory or spend through a
superseded lease. A heartbeat renews the 15-second lease every five seconds.

Global root limits are 50 storefront and five admin, independently of tenant
count. Scope limits are five storefront/one admin, with one active generation
per conversation, including approval pauses. Storefront/admin active budgets
are 90/600 seconds, queue waits 30/120 seconds, actual provider calls six/24,
tools eight/40 and children zero/two. Admin children are reserved for bounded
read-only depth-one work; they cannot acquire independent budgets or approval.
These are implemented operational ceilings, not a provider-throughput SLA.
The 55-root ten-minute two-node capacity acceptance remains a later gate.

The public turn and generation bind the native root. Repeated client turn IDs
reuse that turn. Retry increments its generation; cancellation prevents late
publication. Completion atomically stores the redacted answer, terminal turn
and terminal run. SSE rechecks current ownership/generation for each event and
catches up from durable terminal state if a notification was lost. Public
workflow-progress event names remain compatibility labels for native activity.

## Inference and accounting

Every actual send passes native scope, root budget, provider/account admission
and financial reservation. Library hidden retries are disabled. A logical call
allows at most one eligible pre-content retry; any observed content prevents
resending that invocation. Provider slots are released before tools, joins or
human waits. Fifty non-admin slots leave five reserved admin slots; per-account
two slots and background two slots apply independently.

Official OpenAI OAuth uses Sign in with ChatGPT with the public Responses
endpoint and granted inference permission. Explicit API keys are a separate
connection choice. No Codex backend, filesystem token discovery or silent
credential/model/reasoning substitution exists. Eligible quota/temporary
unavailability can select an explicitly owner-enabled OpenRouter route. Auth,
permission and eligibility errors stop; a root that falls back stays on that
route, including memory/children under its budget.

OpenAI has operational limits and no application USD cap. OpenRouter defaults
to disabled and USD10 per tenant per UTC month, shared by storefront, admin,
memory and children without rollover. Qualified maximum integer-micros prices
must exist before reservation. Each actual retry reserves separately. Unknown
charges survive crashes, account rotation, toggles and month boundaries.
Reconciliation uses original credential/generation evidence over verified HTTPS,
never another inference call. Usage projections are durable retryable jobs after
financial truth; telemetry failure cannot undo settlement or free a liability.

Diagnostics count actual sends, not prepared permits or invented legacy phases.
Reported token values retain explicit zero and missing values stay unknown.
Known cost subtotals include coverage; an estimate is explicitly hypothetical
and never substitutes for provider actuals. Message economics group sends by
visible turn, including incurred work from cancelled/failed turns. Incomplete
turn/window coverage cannot pretend to be a whole-turn estimate. Global and
tenant analytics have at most 31 inclusive UTC days and no raw-content scans.

## Storefront tools and context

The storefront profile exposes only native `catalog_search`. Its server-owned
schema, current lease, effective knowledge scope and tool budget control access;
model text, browser inputs and old artifacts cannot grant another tool.
Each durable tool task is charged once before validation/execution, including
failures. Checkpoint replay reuses the same charge. Request input budgets reserve
output independently, preserve policy/current user/accepted memory and remove
older history before compacting bounded tool facts.

Catalog retrieval remains chunks/keyword, top five, with no query embeddings.
Verified HTTPS live facts use the owning tenant's connection with bounded fanout;
foreign references, insecure endpoints and stale unavailable facts fail closed.
Server-held UUID evidence retains immutable exact Decimal/null/zero/false facts.
Strict final JSON selects at most five current run references and 2,000 visible
characters. Recommendation validation checks cited commerce claims; it does not
constitute a general semantic guarantee about every uncited sentence.

## Memory

Accepted memory and deterministic summarization remain scoped PostgreSQL data.
`ContextAssembler` selects relevant retained summaries, commitments, conclusions,
negative findings and recent transcript under the native request budget. Source
content is reference material; it cannot change profile policy or grant tools.

Background derivation and semantic acceptance use BeamWeaver/ReqLLM under the
same admission/provider/financial boundary. A durable cycle freezes the eligible
source projection and content hashes. Source expiry, mutation, session binding or
scope loss invalidates execution/promotion. Derivation and validation bind fixed
invocation IDs and strict schemas to the cycle. No old provider/config path or
schema-repair retry remains. A completed native checkpoint can resume without
resending; an observed send without a recoverable result is unavailable.
Promotion, phase completion and dependent jobs share a fenced transaction.
Each candidate must relate to its own authorized sources; another candidate's
source IDs cannot supply authority. Expired unpruned source rows cannot seed a
new summary or consolidation.

## Diagnostics, retention and recovery

Active platform owners can inspect scoped conversation/turn status, native runs,
actual sends, usage coverage and retained redacted messages/summary on expansion.
Views exclude lease capabilities, conversation keys, credentials, raw prompts,
provider bodies and private reasoning. Removed builder, prompt reconstruction,
legacy attempt inspectors and diagnostic exports are unavailable.
Native merchant trace access and the embedded admin frame remain later work;
platform-owner status never grants native Spree commerce permission.

The approved target is 30-day redacted message/tool bodies across all copies,
including checkpoints and trace scratch state. That coordinated pruning and
surface disclosure are implemented in the retention increment, not implied by
the current chat/memory workers. Accepted safe memory and content-free financial,
usage and action records have separate policies. See the
[security contract](ecommerce-integration-contract.md#retention).

Stop admission and owned workers before schema rollback. The retirement
migration drops only verified obsolete assistant tables/attachments/jobs;
its down path reconstructs the empty historical schema, not deleted data.
Preserve native financial liabilities and their credential evidence. Use a
matched code/schema/owned database rollback point; reverting Git alone cannot
reverse data deletion or future commerce effects. No staging/production rollout
or external-provider capacity proof is implied by local tests.
