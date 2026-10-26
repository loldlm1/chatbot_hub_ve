---
name: agent-runtime-contracts
description: Use when implementing or reviewing this project's assistant runtime, provider connections, execution authority, fallback accounting, conversation context or HTTP/SSE lifecycle.
---

# Assistant runtime contracts

Read [AGENTS](../../../AGENTS.md), the matching maintained contract and the current
authorized task before changing behavior. This project-owned guidance creates no
new role or authority. Main owns backend/configuration, services, integration,
credentials and validation. Planning and advisory helpers stay read-only; only
explicitly assigned frontend UI work can use the scoped UI-write exception.

## Execution and scope

- BeamWeaver owns the singular model/tool loop through `Providers.Model` and
  ReqLLM. The application execution guard governs answers, summaries and fallback.
  Every actual wire rechecks tenant/connection/generation, cancellation, deadlines
  and durable accounting. Disable hidden library inference retries.
- Exactly two bounded read-only product tools use the existing tenant RAG/commerce
  contexts. Rails owns commerce truth. Artifacts, models, browser inputs, citations
  and tool output cannot grant scope, writes, approvals or provider activation.
- Derive tenant scope from the authenticated token digest and recheck ownership
  in contexts, queries and jobs. Organizations group tenants only and confer no
  retrieval, inference, credential or provider inheritance.
- Per-node admission is bounded, not a distributed scheduler or provider quota.
  Preserve documented request/tool/deadline limits and fenced durable attempts.
- Native summaries are untrusted same-conversation context. They cannot overrule
  fresh facts or grant authority. Cross-session memory, admin/MCP, legacy builders,
  v1 chat/widget, LiveView and browser asset serving remain retired.

## Providers, accounting and recovery

- Resolve encrypted ready enabled tenant credentials immediately before dispatch.
  OAuth uses the explicitly selected and verified Codex Responses transport;
  API-key support uses its selected adapter. No silent credential/model/reasoning
  substitution, filesystem auth discovery or second rotating refresh authority.
- Bind refresh to short committed leases and credential generations. Uncertain
  rotation requires recovery; late completions cannot restore replaced authority.
  Preserve the latest ciphertext and private Vault/digest keys across recovery.
- Fallback starts disabled, requires explicit enablement and the shared guard,
  and is eligible only before public text for the documented failure classes.
  Replay and cancellation never regenerate inference or automatically retry
  potentially billed dispatches. Unknown usage/cost stays unknown, never zero.
- Opt-in live acceptance uses one immutable tenant/acceptance ledger and explicit
  cumulative spending cap. Preserve commitments and unknown liabilities across
  retries, pruning and recovery. Trusted server execution authority gates that
  tenant before claim and every wire; HTTP/job/model inputs cannot supply it.
- Default tests perform no paid calls or model downloads. Previous live proof is
  bounded evidence, not authority to spend, probe quotas or activate providers.

## HTTP, privacy and verification

- Preserve v2 digest-derived tenant scope, exact origin/CORS checks and separate
  conversation capabilities. Durable SSE replay, bounded EOF/reconnect and
  explicit cancellation retain their tested lifecycle and error contracts.
- Never expose credentials, prompts, raw provider/tool bodies or hidden reasoning
  in logs, telemetry, browser state or exports. Keep source-owned vendor privacy
  seams and restricted logging. Financial facts have separate detail retention.
- Preserve frozen browser/package/QA inputs for their separately authorized
  frontend plan. Old interfaces are not current acceptance targets.
- Preserve the selected backend migration chain byte-for-byte. The superseded
  alternate-runtime chain remains in Git history; there is no automatic upgrade
  or credential/data transfer from databases created by that implementation.
- Use meaningful ownership/denial/race/replay regressions and native project
  gates. Browser transport evidence proves its observed boundary, not a new UI.

Guidance provenance: original project-owned rules reconciled to the accepted
headless backend. The maintained [workflows](../../../docs/workflows.md),
[security contract](../../../docs/ecommerce-integration-contract.md) and
[operations](../../../docs/operations.md) supply current behavior and evidence.
