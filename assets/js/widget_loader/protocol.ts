import type { ViewportSnapshot } from "./types";

export interface PageContextSnapshot {
  parentUrl: string;
  pageTitle: string;
}

export const viewportSnapshot = (): ViewportSnapshot => {
  const visual = window.visualViewport;
  const width = Math.round(visual?.width || window.innerWidth || document.documentElement.clientWidth || 1024);
  const height = Math.round(visual?.height || window.innerHeight || document.documentElement.clientHeight || 768);
  const layout = width <= 520 ? "phone" : width <= 900 ? "tablet" : "desktop";
  const canHover = window.matchMedia?.("(hover: hover) and (pointer: fine)")?.matches === true;

  return { width, height, layout, canHover };
};

export const pageContextSnapshot = (): PageContextSnapshot => ({
  parentUrl: window.location.href,
  pageTitle: document.title || ""
});
