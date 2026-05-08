# LLM Provider Evaluation

The app should use LangChain through internal `ChatbotHubVe.LLM` behaviours. Controllers, jobs, and RAG modules should not call provider SDKs directly.

Phase 6 implements the internal boundary with a deterministic fake provider only. Phase 7 keeps that chat-provider boundary unchanged and adds product RAG, local embeddings, vector/hybrid retrieval, and safe citations. Real chat-provider adapters remain deferred until the boundary, persistence, retry policy, widget response lifecycle, and grounding path are stable.

## Initial Provider Strategy

- Prefer cheap, fast external APIs first.
- Keep local inference as an experiment until real traffic proves it is operationally cheaper or required for privacy.
- Route by tenant tier, model quality, retrieval confidence, latency, and cost.
- Store normalized token usage and estimated cost for every assistant attempt.

## MVP Model Candidates

- Cheap/fast default: OpenRouter with a low-cost fast model.
- Balanced fallback: OpenRouter routing to stronger models when needed.
- Quality fallback: OpenAI/Anthropic only when quality or tool discipline justifies cost.
- Local fallback: Ollama/vLLM only after benchmark and capacity planning.

## Evaluation Dimensions

- Median and p95 latency.
- Input/output tokens.
- Estimated cost.
- Tool-call correctness.
- JSON/schema adherence.
- Grounding quality.
- Refusal/fallback behavior.
- Spanish answer quality.
- Product recommendation usefulness.

The first benchmark script should support fake providers in test and real providers only when runtime keys are present.

## Phase 8 Candidate: OpenRouter

OpenRouter is the recommended first real chat-provider phase because it gives one OpenAI-style API surface for multiple models. The adapter should live behind `ChatbotHubVe.LLM` and use `Req`, runtime server-only keys, safe typed errors, normalized usage, and `Bypass` tests.

OpenRouter should not be used as the catalog search engine. Phase 7 retrieval stays local through PostgreSQL, `pg_trgm`, `pgvector`, and the `RAG` boundary so the app spends LLM tokens only on compact grounded answers, not on scanning catalogs.

## Phase 6 Boundary Rules

- Use hub-owned structs for requests, messages, responses, usage, errors, retries, and attempts.
- Keep LangChain/provider structs inside `ChatbotHubVe.LLM` adapters.
- Store LLM attempt metadata, not raw prompts or raw provider payloads.
- Retry only typed transient errors with the same compact request.
- Keep fake provider responses Spanish-first, Venezuela-aware, e-commerce support oriented, and explicit about missing live facts.
