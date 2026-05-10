# Design Token Contract

Use this reference when creating reusable or white-label UI.

## Core Tokens

```css
:root {
  --ppui-background: 0 0% 100%;
  --ppui-foreground: 222 47% 11%;
  --ppui-muted: 210 40% 96%;
  --ppui-muted-foreground: 215 16% 47%;
  --ppui-border: 214 32% 91%;
  --ppui-primary: 221 83% 53%;
  --ppui-primary-foreground: 0 0% 100%;
  --ppui-destructive: 0 84% 60%;
  --ppui-success: 142 71% 45%;
  --ppui-warning: 38 92% 50%;
  --ppui-radius: 14px;
  --ppui-shadow: 0 18px 60px rgb(15 23 42 / 0.18);
  --ppui-z-index: 2147483000;
}
```

## Widget Theme Config

```ts
export type ProductUiTheme = {
  primary?: string
  background?: string
  foreground?: string
  muted?: string
  border?: string
  radius?: string
  shadow?: string
  fontFamily?: string
  launcherPosition?: "bottom-right" | "bottom-left"
  zIndex?: number
  colorScheme?: "light" | "dark" | "system"
}
```

## Rules

- Use semantic tokens in components.
- Do not hardcode brand values deep inside components.
- Keep dark mode values explicit.
- Use token names that describe purpose, not color names.
- Let host applications override tokens safely.
