# Design Principles

Use these principles whenever creating or reviewing UI.

## Product Design Principles

1. Clarity beats decoration.
2. The primary action must be obvious.
3. Information hierarchy should be understandable within two seconds.
4. UI should reduce cognitive load, not display implementation complexity.
5. Components must account for real data: long names, missing images, unavailable products, slow networks, empty states, and errors.
6. Design decisions must support either user intent, business value, trust, accessibility, or speed.
7. Reuse patterns before inventing new ones.
8. Use animation only to clarify state, continuity, or feedback.
9. Build white-label surfaces with tokens, not hardcoded brand styles.
10. Prefer accessible native HTML and proven primitives.

## Visual Direction Menu

Choose one direction per feature:

- Refined minimal: quiet surfaces, crisp hierarchy, elegant spacing.
- Premium SaaS: cards, high clarity, strong actions, polished states.
- Soft commerce: warm, approachable, product-first, friendly assistant tone.
- Luxury editorial: spacious, image-first, restrained typography, high trust.
- Calm support: low anxiety, reassuring states, simple next steps.
- Playful assistant: animated but controlled, friendly, useful starter prompts.
- Dense admin: information-rich, compact, keyboard efficient, filterable.
- Utility dashboard: metrics, tables, charts, clear controls.
- High-conversion ecommerce: CTA clarity, trust cues, price/availability visibility.
- Developer console: precise, compact, logs/status/errors, copyable data.

## Hierarchy Checklist

- Is the top-level title/action clear?
- Is secondary content visually quieter?
- Are related controls grouped?
- Is there enough whitespace around important actions?
- Are destructive actions visually distinct but not overly loud?
- Is status visible without relying on color alone?
- Are long labels handled gracefully?

## Microcopy

Good UI copy is:

- specific
- short
- human
- action-oriented
- honest about limitations
- free from internal jargon

Avoid terms like `tool call`, `vector search`, `provider fallback`, `function execution`, or `RAG retrieval` in customer-facing UI. Translate them into user value.
