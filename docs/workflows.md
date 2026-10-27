# Assistant execution and conversation context

## One execution path

Trusted tenant scope → durable Chat turn → singular `Assistant` → BeamWeaver →
ReqLLM transport → one ready OpenAI connection → optional enabled OpenRouter fallback.
Rails retains commerce truth; tools read derived tenant knowledge and current facts.
No workflow builder, organization inference, AgentMemory, custom planner or alternate
legacy response engine participates. Thin v2 JSON/SSE adapters call the same service;
capabilities authorize one conversation and never select a tenant or provider.

`Chat.submit_turn` validates the active tenant, allowed exact origin and conversation,
then reserves a user/reply sequence pair and inserts user message, turn and Oban job
in one transaction. Repeated client IDs return the accepted turn. A conversation
runs one turn at a time; other conversations can proceed under admission limits.
`Chat.submit_owner_turn(active_owner, scope, session_id, origin, client_turn_id, input)`
reloads active owner authority before using the same service and returns the durable
accepted turn/job result. The caller supplies freshly authorized tenant scope.
Protected owner preview routes bind only the conversation issued into that
owner’s encrypted cookie slot. `ChatStream` shares subscriber admission, durable
catch-up, leases and cleanup across public and owner adapters; each supplies its
own fresh authorization callback before every replay page. Preview reads and
reconnects do not enter the assistant engine.

The shared owner/Next presentation follows opening → explicit Send → durable
receipt → redacted replay. Opening, suggestions and page navigation do not invoke
inference. Closing or host-overlay hiding detaches without cancelling; Stop is
explicit. Lost-submit recovery keeps its original client ID, and replay/cursor
recovery never submits again. Draft, selection and manual reading position survive
render updates and reopen. An empty welcome starts at its top; an empty assistant
placeholder stays hidden until text/cards arrive. Reload creates fresh client state.

The local Spree fixture injects a simulation transport into this same view; its
states do not reach Chat, providers or Rails operations. A future live merchant
companion needs a server-bound staff principal, current delegation/grant checks,
versioned tool authority, approval and unknown-effect reconciliation. The owner
preview cookie slot and public conversation capability cannot supply that authority.
See the [Plan 2 handoff](ecommerce-integration-contract.md#future-merchant-companion-plan-2-discussion).

The worker reconstructs trusted tenant scope from persisted identity. Claiming a
turn advances an immutable attempt generation and records a deadline. Retry accepts
an explicit idempotency key only for the latest eligible failed/cancelled turn,
without another user message. Prior retry keys remain idempotent; stale jobs,
watchdogs and results cannot overwrite a newer generation. Ambiguous sends are
never replayed automatically. Accepted deltas/tool status and one terminal event
commit to the current attempt before notification. Late callbacks cannot append to
an old generation. Reconnection reads these rows without executing the assistant.

A periodic recovery worker runs independently of the inference queue. It excludes
runnable queued jobs before selecting its bounded batch and rechecks lifecycle
state under locks. Lost unsent work fails; a dispatched current run is ambiguous.
Accounting-only repair settles older orphan attempts without changing a live retry
or an existing terminal event. Cancellation committed immediately before a process
crash therefore still converges to safe run/request outcomes. No recovery job
replays possibly billed work. Explicit user retry is a new bounded attempt.

## Native engine and bounds

BeamWeaver 1.0.0 owns model/tool iteration. ReqLLM 1.29.0 supplies transport through
`Providers.Model`, whose durable identity contains references rather than secrets.
Credentials resolve immediately before dispatch after tenant/connection/generation
checks. Production has no fake provider default. API-key fixtures and local hash
embeddings are offline evidence, not proof of real inference or semantic quality.

One application execution guard covers answers, native summary requests and fallback:

- At most eight actual model requests and four tool rounds per turn.
- Native tool calls have six seconds; query embeddings get two seconds to leave
  time for the existing lexical fallback. An orphaned tool start fails the turn
  before later model text or final acceptance and emits only failed tool status.
- A 120-second total deadline and at most 45 seconds per provider request.
- Per-node admission defaults to 50 global and five concurrent requests per tenant;
  permits close on success, failure, cancellation or owner termination.
- Connection cooldown respects bounded Retry-After; OpenRouter has minimum spacing.
- Hidden transport/library inference retries are disabled. Each permitted wire
  dispatch reserves durable request accounting and passes the current guard.
- One eligible fallback can activate before public text. Authentication, ownership,
  scope and tool-policy failures are ineligible. After text, fail the current attempt.

These are local per-node admission ceilings, not a deployment-wide scheduler or
shared-account quota promise. Provider refresh has its own committed lease authority.
No quota/reset probe or credit-reset action exists on this selected transport.

## Product tools and authority

Exactly two native tools are available: `search_products` and `read_product_facts`.
Server scope never comes from model arguments. Strict schemas bound search text,
result count and registered turn-local product references. Queries return at most
five public products. Product references are not native cart/variant authority.
No arbitrary URL, credential selection, commerce mutation or support handoff exists.

Each native search binds its trace to the persisted tenant, conversation, user input
and current attempt; trace plus domain retrieval usage commit together. Product and
connection ownership are rechecked. Fresh read-only commerce calls use encrypted
server credentials and bounded cancellation-aware tasks. Price, currency and other
facts preserve decimal/null and explicit false/zero. Current live facts supersede
catalog fallback; citation and model projections use the same accepted evidence.

Tool call batches are validated before native normalization can truncate them.
Unknown tools, malformed arguments, excessive calls/rounds or oversized results fail
closed. No model text, artifact, summary, browser state or callback grants authority.

## Context and native summaries

The assistant receives static trusted instructions, quoted tenant expertise,
a redacted same-conversation summary/recent window and scoped product evidence.
Operator notes never become model context. Shopper answers are Spanish; profile,
conversation and product text remain untrusted data. There is no cross-session
search, peer card, dreaming, autonomous memory write or durable agent checkpoint.

The whole input includes instructions, schemas, history/tool pairs, summary and
reserved output capacity. Conservative byte-based token estimates are application
headroom, not exact tokenization or provider usage. Native summarization selects
a bounded older prefix while preserving a recent tail and latest input; a message
count trigger also prevents many short turns exhausting the history-row ceiling.

One BeamWeaver summarization mechanism uses the same guarded provider path. Summary
output requests at most 512 provider tokens where supported and is capped at
512 bytes by the application. OAuth strips provider output-token limits, so the
application byte/deadline bounds remain authoritative.
Summary calls count toward the shared request/deadline budgets. Failed compaction
cannot silently invoke a second trimming/retry system. Compression is not lossless
and is not claimed to reduce total cost in every conversation.

Summary text, covered sequence and expected conversation version are only proposed
until the current attempt's redacted answer is accepted. Reply, summary and version
commit together under tenant/session/turn locks. Cancellation, deadline, stale retry,
changed version or suspended tenant prevents late acceptance. Provider failure after
partial text stores no partial assistant reply and leaves the accepted summary intact.
Summaries expire with the conversation, at most seven days, and never override facts.

## Safe evidence and recovery

Privileged local inspection can call `Providers.list(scope)` for safe connection
projections and `Assistant.Audit.get_request(scope, request_id)` for an owned
accounting receipt. `mix assistant.status --tenant-public-id <public-id>` reports
connections and quota capability, without inference or refresh; it is not a run list.
The owner interface authorizes the owner and selected tenant before these reads.
For a turn's bounded request list, join `Assistant.RunRequest` to `Assistant.Run`
on `run_id`, filter both `tenant_id` values to `scope.tenant_id` and the run's
`turn_public_id` to the owned turn's public ID, order and limit the result. Project only IDs,
selected/actual model, purpose, status, token counts and known/unknown cost.
Never expose arbitrary Ecto rows, provider payloads, prompts or credentials.

`assistant_runs` and `assistant_run_requests` retain bounded identity, model/provider,
outcome, timing, tool counters, configuration hashes and known-or-unknown usage/cost.
Selected model and validated provider-reported actual model are distinct. Model-only
receipts never manufacture numeric usage. Unknown provider usage/cost stays null; explicit zero stays zero. Provider-reported
cost is distinct from an application estimate. No native normalized zero or catalog
price is substituted for missing provider receipt evidence. Generic domain counts
remain separate from this accounting; no pricing/economics administration is retained.

The opt-in live runner persists an immutable acceptance ID, tenant, limit and pinned
model/provider/pricing fingerprint. Each actual OpenRouter wire commits US$0.10;
commitments are never refunded. One paid request may remain unresolved at a time.
Unknown terminal cost blocks the next paid wire; a later higher receipt is retained
and an overshoot halts the ledger. Native summaries and fallback share the same
wire guard. The ledger survives request pruning and process restarts. Its presence
requires trusted acceptance authority before claim and every dispatch, including
competing workers; no browser/model field can grant that authority.

Raw tracing is disabled before capture, including inherited trace context.
The narrow native library adaptations are recorded in
[BeamWeaver provenance](../vendor/beam_weaver.provenance.json). Native
stream envelopes, graph state, hidden reasoning, tool arguments/results and provider
bodies never pass through public event callbacks or routine logs. Only closed redacted
text/tool status projections leave the engine. Hosted exporters are not adopted.
A transport failure or ambiguous billable request records bounded failure/unknown
accounting and does not silently replay the turn.

The old control-plane tables and exclusive services are retired. Protected historical
[Mermaid](diagrams/agentic-workflow-builder/planned_tool_answer.mmd),
[sidecar](fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json),
[compiled example](fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json),
[validation example](fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json)
and [schemas](schemas/agentic-workflow-builder/) are retained reference bytes only;
they are non-executable and confer no live authority.

Rollback disables new intake/producers and restores a matched pre-sprint source/DB
boundary. The destructive terminal schema cleanup has no synthetic migration down.
Preserve the latest encrypted provider authority and Vault key independently: source
or database rollback cannot undo upstream refresh rotation. Never restore a stale
refresh token or revive an implicit legacy inference fallback. See
[operations](operations.md#recovery-and-infrastructure).
