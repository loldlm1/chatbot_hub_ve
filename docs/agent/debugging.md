# Phoenix Debugging Guide

Read the shared protocol first:
`/home/loldlm/rails_projects/spree_store_ve/docs/observability-debugging.md`.

Phoenix owns the Agentic Assistant Platform widget, chat, RAG/search, LLM
routing, tenant-scoped telemetry, Oban work, and platform runtime diagnostics.
Start Phoenix debugging from tenant-safe public IDs, telemetry boundaries,
bounded logs, and `debug_session_id`.

Useful local checks:

```bash
mix format --check-formatted
mix test path/to/test_file.exs
mix precommit
```

Useful staging log checks:

```bash
kamal app logs -d staging --lines 200
kamal app logs -d staging --since 15m --lines 300
```

Phoenix Sentry project: `agentic-assistant-platform-ve-phoenix`.

Keep real `SENTRY_DSN` values only in ignored env/deploy state. Do not log
widget tokens, integration/admin tokens, raw prompts, raw customer messages,
raw transcripts, provider payloads, e-commerce credentials, auth headers, or
full request/response bodies.

Safe Phoenix correlation fields include `debug_session_id`, request ID, service,
environment, release/image tag, tenant public ID, chat session public ID, chat
turn public ID, retrieval trace public ID, and bounded error summaries.

When reviewing a bundle, read `manifest.json`, `browser-console.jsonl`,
`network.jsonl`, `sentry.md`, then `phoenix.log`. Use scrubbed telemetry and
public IDs before requesting any narrower follow-up log slice.

