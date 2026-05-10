# Accessibility Checklist

Use this as a practical WCAG-oriented checklist for UI work.

## Semantic Structure

- Use semantic HTML before ARIA.
- Use headings in logical order.
- Use buttons for actions and links for navigation.
- Use lists for lists.
- Use form labels tied to inputs.

## Keyboard

- All interactive elements are keyboard reachable.
- Focus order follows visual order.
- Focus is visible.
- Dialogs/sheets manage focus correctly.
- Escape closes dismissible overlays when appropriate.
- No keyboard traps.

## Screen Readers

- Controls have accessible names.
- Icon-only buttons have labels.
- Loading/status changes are announced when important.
- Decorative icons/images are hidden from assistive tech.
- Product images have useful alt text or are marked decorative when redundant.

## Contrast and Visual Perception

- Body text has sufficient contrast.
- Muted text is still readable.
- Focus rings are visible in light and dark themes.
- Error/success/warning states do not rely on color alone.
- Borders and dividers are visible enough to communicate structure.

## Motion

- Respect `prefers-reduced-motion`.
- Avoid motion that blocks task completion.
- Avoid infinite animation unless it communicates active loading.

## Touch and Mobile

- Touch targets are comfortably tappable.
- Critical actions are not too close together.
- Widget does not block important host-page controls.
- Inputs remain usable with mobile keyboard open.

## AI/Chat Accessibility

- Streaming content should not constantly steal focus.
- New messages should be announced politely when appropriate.
- Users should be able to pause, stop, retry, or send a new message.
- Tool status should be text, not only spinner animation.

## Review Questions

- Can a user complete the main task with keyboard only?
- Can a screen-reader user understand the component purpose?
- Are visible labels present where they help all users?
- Does the component remain usable at 200% zoom?
- Does dark mode preserve contrast?
