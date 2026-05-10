# Example: Ecommerce Product Assistant Widget Brief

## Component Name

ProductAssistantWidget

## User Goal

Let shoppers ask product, order, sizing, availability, and return questions without leaving the storefront.

## Business Goal

Increase conversion, reduce support tickets, and preserve checkout flow.

## Surface

Embeddable floating widget.

## Required States

- closed launcher
- open welcome state
- starter prompts
- user message
- assistant streaming
- catalog search running
- product recommendation result
- order lookup result
- error/retry
- rate-limited/degraded
- human handoff
- mobile compact view

## Integration Requirements

- script-tag loader
- safe public config
- CSS variable theme overrides
- no global CSS pollution
- teardown method
- mobile safe-area support
- no blocking host page load

## Product Card Requirements

- image slot
- title
- price
- stock status
- reason why it matches
- CTA
- secondary action
