# Implementation Guidelines

## General

- Respect the existing stack.
- Keep components small and named by responsibility.
- Prefer explicit props and clear data contracts.
- Keep visual tokens outside business logic.
- Avoid global CSS side effects.
- Avoid adding dependencies unless needed.
- Include useful state handling from the first version.

## React / TypeScript

Recommended structure:

```txt
components/
  product-assistant/
    product-assistant.tsx
    product-assistant-launcher.tsx
    product-assistant-panel.tsx
    product-assistant-message.tsx
    product-recommendation-card.tsx
    product-assistant.types.ts
```

Guidelines:

- Use TypeScript types for public props.
- Keep async state explicit.
- Use composition over large conditional components.
- Prefer Radix/shadcn patterns for overlays and interactive primitives.
- Keep theme values as CSS variables.
- Design for tree-shaking and small bundles in embeddable widgets.

## Phoenix LiveView / HEEx

Recommended structure:

```txt
lib/my_app_web/components/
  product_assistant_components.ex
lib/my_app_web/live/
  product_assistant_live.ex
assets/js/hooks/
  product_assistant_hook.js
```

Guidelines:

- Prefer function components for reusable UI.
- Use assigns for explicit state.
- Use LiveView streams for long message lists where appropriate.
- Use JS hooks only for behavior that cannot be handled server-side.
- Use HEEx semantic markup.
- Keep Tailwind classes consistent with project tokens.

## Styling

Prefer tokenized values:

```css
--assistant-primary
--assistant-background
--assistant-foreground
--assistant-muted
--assistant-border
--assistant-radius
--assistant-shadow
--assistant-z-index
```

Avoid one-off random values unless creating a carefully justified visual detail.

## Testing Guidance

At minimum, validate:

- renders default state
- renders loading state
- renders empty state
- renders error state
- handles long content
- supports keyboard interaction
- does not break on mobile width
- accepts theme overrides
- does not leak global styles in embeddable mode

## Performance Guidance

- Do not block host page rendering.
- Lazy-load heavy widget code after initial storefront load.
- Avoid shipping large icon packs or animation libraries unnecessarily.
- Use streaming for AI responses.
- Use skeletons or progress states for slow operations.
- Memoize expensive rendering only when necessary.
