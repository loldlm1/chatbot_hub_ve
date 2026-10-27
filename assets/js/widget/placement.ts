import type { Placement, Presentation } from "./types.js";

/** Only explicit host insets and the visual viewport affect placement. */
export function placementController(host: HTMLElement, presentation: Presentation, initial: Placement, onHidden: () => void) {
  let placement = { ...initial };
  const bound = (value: number | undefined) => typeof value === "number" && Number.isFinite(value) ? Math.min(2000, Math.max(0, value)) : 0;
  const update = () => {
    host.hidden = placement.hidden === true;
    if (host.hidden) onHidden();
    host.style.setProperty("--widget-host-bottom", `${bound(placement.bottom)}px`);
    host.style.setProperty("--widget-host-right", `${bound(placement.right)}px`);
    host.style.setProperty("--widget-host-top", `${bound(placement.top)}px`);
    const viewport = window.visualViewport;
    const obscured = viewport ? Math.max(0, window.innerHeight - viewport.height - viewport.offsetTop) : 0;
    host.style.setProperty("--widget-keyboard-inset", `${Math.round(obscured)}px`);
    host.style.setProperty("--widget-viewport-height", `${Math.round(viewport?.height ?? window.innerHeight)}px`);
    host.dataset.presentation = presentation;
  };
  window.addEventListener("resize", update);
  window.visualViewport?.addEventListener("resize", update);
  window.visualViewport?.addEventListener("scroll", update);
  update();
  return {
    update(value: Placement) { placement = { ...placement, ...value }; update(); },
    destroy() {
      window.removeEventListener("resize", update);
      window.visualViewport?.removeEventListener("resize", update);
      window.visualViewport?.removeEventListener("scroll", update);
    },
  };
}
