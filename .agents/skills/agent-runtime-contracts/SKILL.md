---
name: agent-runtime-contracts
description: Use when implementing or reviewing this project's agent runtime, provider connections, MCP authority, approvals, fallback allowances, checkpoints or execution traces.
---

# Agent runtime contracts

Read [AGENTS](../../../AGENTS.md), the relevant maintained project contract and
the current authorized sprint before changing behavior. This is project-owned
guidance for the named project researcher, frontend specialists and reviewer; it creates no new role or
authority. Main owns runtime/backend writes, services, external actions and checks
outside assigned UI scope. During authorized execution only the project frontend
may edit exact UI source/assets/tests assigned by main; planning stays read-only.

## Execution and provider boundaries

- Agent execution stays in Elixir: BeamWeaver controls the model/tool loop;
  the project ChatModel bridge uses ReqLLM. Preserve actual package contracts;
  framework checkpoints do not supply tenant authorization or scheduling.
- Every actual provider dispatch, including memory, retries and children, must
  pass the common scope/admission boundary. Disable library automatic retries.
  A logical invocation can contain multiple separately identified dispatches.
- Tenant credentials belong to that tenant. Organization credentials belong
  to the organization, independently of its retrieval memberships. Missing
  bindings return bounded unavailable; never borrow a member tenant's account.
- OpenAI OAuth uses the official public Responses endpoint and explicit granted
  plan permission. No Codex backend route, filesystem auth discovery, silent
  API-key substitution or unsupported model/reasoning substitution.
- Account connection, model discovery and completed inference are separate
  evidence. The user permits later sprints without live OAuth proof; keep that
  proof pending and unverified connections disabled. Commercial eligibility
  remains a separate release gate.
- ReqLLM streaming can retry by default; explicitly set zero hidden retries.
  EOF or a generic finish event does not establish response.completed. Close
  transport on early halt and exclude private reasoning from projections.

## Ownership, approvals and costs

- Use shared PostgreSQL ownership/leases/fences and Oban recovery. ETS alone
  cannot enforce global limits. Release provider slots before tool/human waits.
  Children share the root budgets and cannot grant scope or approve writes.
- Admin MCP acts under current native Spree staff/store authorization. Discovery
  annotations, model text and browser claims never grant tool authority.
- Each write needs an exact preview, expiring single-use approval and native
  mutation-time preconditions. Rechecking before dispatch leaves a race.
  Unsupported preconditions make that operation unavailable.
- Unknown effects are never automatically retried. Reconcile using authoritative
  native evidence under current operation permission; platform-owner status
  alone grants no commerce authority. Subsequent writes need fresh approval.
- OpenAI has no application USD cap. OpenRouter is default-off and controlled
  only by platform owners: default USD10 per tenant per UTC calendar month,
  without rollover. Merchant trace access grants no spending controls.
- Reserve integer USD micros atomically before each OpenRouter dispatch. Retain
  unknown liabilities through crashes, retries, renewal, rotation and toggles;
  zero is different from unknown. Usage telemetry is not the financial ledger.

## Credentials, transport and traces

- Reload current owner authority for sensitive changes. Bind OAuth state to a
  single-use expiring server-side attempt and initiating owner/session/scope.
  Keep PKCE and tokens out of signed browser sessions, assigns, URLs and logs.
- Use authenticated encrypted server credentials and a private real-use key.
  Public development fixture keys cannot protect real provider credentials.
- Content traffic uses HTTPS/WSS, including local acceptance. The official
  HTTP127.0.0.1 OAuth loopback callback is a narrow exception, never chat transport.
  Preserve outbound verification and reject origin/endpoint downgrades.
- Capture only first-party scrubbed content, retained30 days across every copy.
  Credential values and hidden reasoning never enter capture. Content-free
  financial/effect audit and accepted safe memory have separate policies.
- Tenant merchant traces require current native trace permission and ownership.
  Organization traces do not inherit merchant access from retrieval membership.

## Verification routes

Use meaningful scope/denial/race/restart regressions, native project gates and
bounded real browser evidence. Isolate shared-pool two-node tests from ordinary
SQL Sandbox tests; use committed owned fixtures and stop peers before cleanup.
Keep public widget/SSE contracts and Rails commerce ownership intact.

Guidance provenance: accepted project decisions and pinned on-demand review of
`review-multi-agent-orchestration` and `api-security-best-practices` at
`4b57740b1048475aeb21d9adfc9ecea0affa97b7`. This file contains original project
rules, not copied upstream bundle content. See the maintained
[workflows](../../../docs/workflows.md),
[security contract](../../../docs/ecommerce-integration-contract.md) and
[operations](../../../docs/operations.md) for implemented-state evidence.
