# LLM Provider Evaluation

The app should use LangChain through internal `ChatbotHubVe.LLM` behaviours. Controllers, jobs, and RAG modules should not call provider SDKs directly.

## Initial Provider Strategy

- Prefer cheap, fast external APIs first.
- Keep local inference as an experiment until real traffic proves it is operationally cheaper or required for privacy.
- Route by tenant tier, model quality, retrieval confidence, latency, and cost.
- Store normalized token usage and estimated cost for every assistant attempt.

## MVP Model Candidates

- Cheap/fast default: Groq small/instant models.
- Balanced fallback: stronger Groq or Gemini Flash-style models.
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
