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
The immutable admin profile uses native TODO planning, at most two foreground
read-only children and per-call human review for qualified writes. A connected account or
model listing does not authorize inference: the exact connection, credential
version, profile/model/reasoning selection and completed proof must match.
Bounded real OAuth proof, storefront retrieval and native admin reads passed
locally on 2026-10-24. Each current registration still requires its own exact
profile proof; these calls establish neither commercial eligibility nor throughput.

## Durable ownership and scheduling

PostgreSQL stores scoped runs, events, leases, checkpoints, tool charges and
provider dispatches. Oban executes/reclaims work; ETS is only a cheap local gate.
A run has exactly one tenant or organization owner. Organization retrieval
membership does not provide a tenant's credentials, admission or allowance.
Each execution reloads active scope/session/knowledge bindings and its fence.
Late workers cannot publish, checkpoint, promote memory or spend through a
superseded lease. A heartbeat renews the 15-second lease every five seconds. Ordinary lease work
shares a transaction advisory gate and locks root before child. Claims and
provider preparation share that gate, with separate short capacity locks around
counts and reservations. Root claims use a transaction try-lock and native Oban
snoozing under contention, releasing database connections between retries without
extending the original queue deadline. Heartbeats take both capacity locks before extending
counted leases. Financial settlement and control mutations take global
exclusivity; callbacks never upgrade the shared gate. Invocation ownership uses
canonical UUIDs and a separate advisory namespace. Validation refreshes database
time after authority locks and later capacity/provider waits.

Global root limits are 50 storefront and five admin, independently of tenant
count. Scope limits are five storefront/one admin, with one active generation
per conversation, including approval pauses. Storefront/admin active budgets
are 90/600 seconds, queue waits 30/120 seconds, actual provider calls six/24,
tools eight/40 and children zero/two. Admin children are reserved for bounded
read-only depth-one work; they cannot acquire independent budgets or approval.
These are implemented operational ceilings, not a provider-throughput SLA.
The 55-root ten-minute two-node synthetic capacity acceptance passed locally;
admission and end-to-end queue latency are reported separately in [operations](operations.md).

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
The owner run monitor is `/admin/agent-runs`. List/detail initially expose metadata;
message/tool bodies load only on explicit expansion and renewed authorization.
Merchant list/detail/content APIs require current native trace permission and the
run's immutable tenant/store/issuer binding. Organization runs stay owner-only.
Platform-owner or trace status never grants native Spree commerce permission.

Messages, tool bodies, child scratch state, checkpoints and pending checkpoint
writes have a maximum 30-day lifetime, shortened to the earliest copied source.
Expired bodies are unreadable before scheduled cleanup; fenced writes cannot
recreate expired checkpoints. The hourly runtime pruner also handles disabled
owners, clears approval bodies and preserves unknown-effect holds and identities.
Chat, retrieval and raw memory workers remove their respective copies. Accepted
safe memory and content-free financial, usage and action records keep separate
policies. Widget/frame surfaces disclose content retention. See the
[security contract](ecommerce-integration-contract.md#retention).

Stop admission and owned workers before schema rollback. The retirement
migration drops only verified obsolete assistant tables/attachments/jobs;
its down path reconstructs the empty historical schema, not deleted data.
Preserve native financial liabilities and their credential evidence. Use a
matched code/schema/owned database rollback point; reverting Git alone cannot
reverse data deletion or future commerce effects. No staging/production rollout
or external-provider capacity proof is implied by local tests.

## Native Spree admin execution

Only current Spree staff already authorized to manage OAuth applications can
connect. A configured RSA public key verifies a 60-second single-use bootstrap,
bound to exact HTTPS issuer/audience, tenant UUID alias, store, actor, client and
nonce. Native public-client S256 consent grants stay encrypted server-side.
Browser capabilities are digest-backed, held in memory and expire within 15 minutes.
Renewal requires a fresh Rails bootstrap for the same actor; it rotates the
capability and fences prior work. Logout/revocation cannot restore an old grant.

The admin tools intersect a freshly discovered, hashed native manifest with
application policy and current Rails permission checks. Children can read only,
share the root budgets and cannot spawn descendants. Read tools cover bounded
resource lookup/search and reporting. Search uses JSON:API sort fields such as
`-created_at,name`; reports span at most 31 inclusive days and 100 rows.
Import attachment inspection/status and asynchronous exports remain unavailable:
the former lack bounded safe output, and export creation changes native state.

The only qualified write is a nondefault stock location's `admin_name`, including
its customer pickup-label consequence. Its exact resource ID, before/after values,
action digest and expiry must be shown before an explicit approve/reject decision.
Native Rails approval is single-use; mutation-time locks recheck current authority
and the resource state. Tool labels and annotations never grant write authority.
BeamWeaver checkpoints resume the reviewed call without repeating its first model
request. Model dispatch, tools and children share the same admitted root limits. Oversized
model context drops older completed exchanges as complete call/result groups,
retaining current user input, the newest group and system policy. The model sees
an omission notice; authoritative state, approval arguments and checkpoints stay
exact. An oversized required request returns bounded unavailable.

Before dispatch, PostgreSQL stores a content-free effect intent and consumes the
approval. Timeout, cancellation, lost authority, worker death or a missing response
cannot establish absence: the root holds its conversation as `blocked_unknown`.
Recovery never requeues that write. A current staff member with the native
operation permissions can request its authoritative receipt. Only `applied` or
`confirmed_not_applied` releases the hold, ending the old run without resending.
A later write always needs a new preview and approval. Platform owner or trace
access alone supplies no commerce authority.
