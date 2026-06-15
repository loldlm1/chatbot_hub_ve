import type { FrameBox, LoaderConfig, ViewportSnapshot } from "./widget_loader/types";
import { pageContextSnapshot, viewportSnapshot } from "./widget_loader/protocol";

(() => {
  const SCRIPT_ATTR = "data-agentic-assistant-platform-ve-loader";
  const CONTAINER_ID = "aapv-widget-iframe-container";
  const API_NAME = "AgenticAssistantPlatformVeWidget";
  const DEFAULT_Z_INDEX = 2147483000;
  const LOCATION_EVENT = "aapv:location-change";

  const script = document.currentScript as HTMLScriptElement | null;

  if (!script || script.dataset.loaded === "true") {
    return;
  }

  script.dataset.loaded = "true";
  script.setAttribute(SCRIPT_ATTR, "true");

  const tenantPublicId = (script.dataset.tenantPublicId || "").trim();
  const organizationPublicId = (script.dataset.organizationPublicId || "").trim();
  const assistantPublicId = (script.dataset.assistantPublicId || "").trim();
  const widgetKind = organizationPublicId ? "organization" : "tenant";
  const scopePublicId = widgetKind === "organization" ? organizationPublicId : tenantPublicId;
  const widgetToken = (script.dataset.widgetToken || "").trim();
  const platformOrigin = script.dataset.platformOrigin || new URL(script.src, window.location.href).origin;
  const framePath = script.dataset.framePath || "/widget/v1/frame";
  const zIndex = Number.parseInt(script.dataset.zIndex || "", 10) || DEFAULT_Z_INDEX;
  const clearanceSelector = (script.dataset.clearanceSelector || "").trim();
  const protectedContentSelector = (script.dataset.protectedContentSelector || "").trim();
  const clearancePolicy = (script.dataset.clearancePolicy || "").trim();
  const usesCompactHidePolicy = clearancePolicy === "ecommerce-compact-hide-v3";
  const usesStablePlacement =
    !usesCompactHidePolicy && (clearancePolicy === "ecommerce-stable-v2" || protectedContentSelector.length > 0);

  if (!scopePublicId || !widgetToken) {
    return;
  }

  const previous = window.AgenticAssistantPlatformVeWidget;
  if (
    previous &&
    typeof previous.matches === "function" &&
    previous.matches({
      widgetKind,
      tenantPublicId,
      organizationPublicId,
      assistantPublicId,
      widgetToken,
      platformOrigin,
      framePath
    }) &&
    typeof previous.isMounted === "function" &&
    previous.isMounted()
  ) {
    previous.refresh?.();
    return;
  }

  if (previous && typeof previous.destroy === "function") {
    previous.destroy();
  }

  document.getElementById(CONTAINER_ID)?.remove();

  const container = document.createElement("div");
  container.id = CONTAINER_ID;
  container.style.position = "fixed";
  container.style.right = "16px";
  container.style.bottom = "16px";
  container.style.width = "84px";
  container.style.height = "84px";
  container.style.border = "0";
  container.style.zIndex = String(zIndex);
  container.style.background = "transparent";
  container.style.colorScheme = "normal";
  container.style.transition = "none";

  const iframe = document.createElement("iframe");
  iframe.title = script.dataset.title || "Chat de soporte";
  const frameParams = new URLSearchParams();

  if (widgetKind === "organization") {
    frameParams.set("widget_kind", "organization");
    frameParams.set("organization_public_id", organizationPublicId);

    if (assistantPublicId) {
      frameParams.set("assistant_public_id", assistantPublicId);
    }
  } else {
    frameParams.set("tenant_public_id", tenantPublicId);
  }

  iframe.src = `${platformOrigin}${framePath}?${frameParams.toString()}`;
  iframe.allow = "clipboard-write";
  iframe.referrerPolicy = "no-referrer";
  iframe.style.width = "100%";
  iframe.style.height = "100%";
  iframe.style.border = "0";
  iframe.style.display = "block";
  iframe.style.background = "transparent";

  container.appendChild(iframe);
  document.body.appendChild(container);

  let currentPosition = "bottom_right";
  let currentMode = "compact";
  let currentOpen = false;
  let currentHidden = false;
  let frameBoxScheduled = false;
  let shouldPostViewport = false;
  let mutationObserver = null;

  const viewport = viewportSnapshot;
  const pageContext = pageContextSnapshot;

  const postViewport = () => {
    postToFrame({ type: "aapv:viewport", viewport: viewport() });
  };

  const postPageContext = () => {
    postToFrame({ type: "aapv:page", ...pageContext(), parentViewport: viewport() });
  };

  const visibleElementsForSelector = (selector) => {
    if (!selector) {
      return [];
    }

    try {
      return Array.from(document.querySelectorAll(selector));
    } catch (_error) {
      return [];
    }
  };

  const visibleRectForElement = (element, frameViewport) => {
    if (container.contains(element)) {
      return null;
    }

    const rect = element.getBoundingClientRect();
    const style = window.getComputedStyle(element);

    if (
      rect.width <= 0 ||
      rect.height <= 0 ||
      rect.bottom <= 0 ||
      rect.top >= frameViewport.height ||
      rect.right <= 0 ||
      rect.left >= frameViewport.width ||
      style.visibility === "hidden" ||
      style.display === "none"
    ) {
      return null;
    }

    return {
      left: rect.left,
      top: rect.top,
      right: rect.right,
      bottom: rect.bottom
    };
  };

  const clearancePriorityForElement = (element) => {
    const explicitPriority = (element.dataset.agenticAssistantPlatformClearancePriority || "").trim().toLowerCase();

    if (explicitPriority === "soft" || explicitPriority === "hard") {
      return explicitPriority;
    }

    const target = (element.dataset.agenticAssistantPlatformClearanceTarget || "").trim();

    if (target === "product-quick-add" || target === "product-view-options") {
      return "soft";
    }

    return "hard";
  };

  const visibleClearanceRects = (frameViewport) => {
    return visibleElementsForSelector(clearanceSelector)
      .map((element) => visibleRectForElement(element, frameViewport))
      .filter(Boolean);
  };

  const visiblePlacementRegions = (frameViewport) => {
    const clearanceRegions = visibleElementsForSelector(clearanceSelector)
      .map((element) => {
        const rect = visibleRectForElement(element, frameViewport);

        if (!rect) {
          return null;
        }

        return {
          ...rect,
          kind: "clearance",
          priority: clearancePriorityForElement(element),
          target: (element.dataset.agenticAssistantPlatformClearanceTarget || "").trim()
        };
      })
      .filter(Boolean);

    const protectedRegions = visibleElementsForSelector(protectedContentSelector)
      .map((element) => {
        const rect = visibleRectForElement(element, frameViewport);

        if (!rect) {
          return null;
        }

        return {
          ...rect,
          kind: "protected",
          priority: "hard",
          target: (element.dataset.agenticAssistantPlatformProtectedContent || "").trim()
        };
      })
      .filter(Boolean);

    return clearanceRegions.concat(protectedRegions);
  };

  const frameRectForBox = (box, frameViewport) => {
    const left = box.left == null ? frameViewport.width - box.right - box.width : box.left;
    const top = box.top == null ? frameViewport.height - box.bottom - box.height : box.top;

    return {
      left,
      top,
      right: left + box.width,
      bottom: top + box.height
    };
  };

  const intersectionArea = (first, second) => {
    const width = Math.min(first.right, second.right) - Math.max(first.left, second.left);
    const height = Math.min(first.bottom, second.bottom) - Math.max(first.top, second.top);

    if (width <= 4 || height <= 4) {
      return 0;
    }

    return width * height;
  };

  const intersects = (first, second) => intersectionArea(first, second) > 0;

  const placementScore = (box, regions, frameViewport) => {
    const frameRect = frameRectForBox(box, frameViewport);
    let hardOverlapArea = 0;
    let softOverlapArea = 0;
    let protectedOverlapArea = 0;

    for (const region of regions) {
      const area = intersectionArea(frameRect, region);

      if (area <= 0) {
        continue;
      }

      if (region.priority === "soft") {
        softOverlapArea += area;
      } else {
        hardOverlapArea += area;
      }

      if (region.kind === "protected") {
        protectedOverlapArea += area;
      }
    }

    return { hardOverlapArea, softOverlapArea, protectedOverlapArea };
  };

  const applyClearance = (box, frameViewport, gutter) => {
    const clearanceGap = frameViewport.layout === "phone" ? 10 : 12;
    let next = { ...box };

    for (const target of visibleClearanceRects(frameViewport)) {
      const frameRect = frameRectForBox(next, frameViewport);

      if (!intersects(frameRect, target)) {
        continue;
      }

      next.bottom = Math.max(next.bottom, frameViewport.height - target.top + clearanceGap);
    }

    const maxHeight = Math.max(84, frameViewport.height - next.bottom - gutter);

    if (next.height > maxHeight) {
      next.height = maxHeight;
    }

    return next;
  };

  const boxWithSide = (box, side, gutter) => ({
    ...box,
    left: side === "left" ? gutter : null,
    right: side === "right" ? gutter : null
  });

  const clamp = (value, minimum, maximum) => Math.min(Math.max(value, minimum), maximum);

  const edgeTabBox = (side, frameViewport, gutter, verticalRatio = 0.58) => {
    const size = 84;
    const exposedWidth = frameViewport.layout === "desktop" ? 64 : 56;
    const hiddenWidth = size - exposedWidth;
    const top = clamp(
      Math.round(frameViewport.height * verticalRatio - size / 2),
      gutter,
      Math.max(gutter, frameViewport.height - size - gutter)
    );

    return {
      width: size,
      height: size,
      top,
      bottom: null,
      left: side === "left" ? -hiddenWidth : null,
      right: side === "right" ? -hiddenWidth : null
    };
  };

  const commerceSurfaceForRegions = (regions) => {
    const path = window.location.pathname.toLowerCase();
    const pathSegments = path.split("/").filter(Boolean);

    if (pathSegments.includes("checkout") || regions.some((region) => region.target?.startsWith("checkout-"))) {
      return "checkout";
    }

    if (pathSegments.includes("cart") || regions.some((region) => region.target?.startsWith("cart-"))) {
      return "cart";
    }

    return "storefront";
  };

  const chooseCompactHidePlacement = (baseBox, frameViewport, isCompactLauncher) => {
    if (!isCompactLauncher) {
      return { box: baseBox, hidden: false };
    }

    const regions = visiblePlacementRegions(frameViewport);
    const surface = commerceSurfaceForRegions(regions);

    if (surface !== "cart" && surface !== "checkout") {
      return { box: baseBox, hidden: false };
    }

    const blockingRegions = regions.filter((region) => region.priority !== "soft");
    const score = placementScore(baseBox, blockingRegions, frameViewport);

    return {
      box: baseBox,
      hidden: score.hardOverlapArea > 0 || score.protectedOverlapArea > 0
    };
  };

  const chooseStablePlacement = (baseBox, frameViewport, gutter, isOpen) => {
    const regions = visiblePlacementRegions(frameViewport);

    if (regions.length === 0) {
      return { box: baseBox, hidden: false };
    }

    const preferredSide = baseBox.left == null ? "right" : "left";
    const oppositeSide = preferredSide === "right" ? "left" : "right";
    const candidates = [
      { box: baseBox, hidden: false, rank: 0 }
    ];

    if (!(frameViewport.layout === "phone" && isOpen)) {
      candidates.push({ box: boxWithSide(baseBox, oppositeSide, gutter), hidden: false, rank: 1 });
    }

    if (!isOpen) {
      const edgeRatios = frameViewport.layout === "desktop" ? [0.58] : [0.42, 0.54, 0.66];
      let edgeRank = 2;

      for (const ratio of edgeRatios) {
        candidates.push({ box: edgeTabBox(preferredSide, frameViewport, gutter, ratio), hidden: false, rank: edgeRank });
        edgeRank += 1;
      }

      for (const ratio of edgeRatios) {
        candidates.push({ box: edgeTabBox(oppositeSide, frameViewport, gutter, ratio), hidden: false, rank: edgeRank });
        edgeRank += 1;
      }
    }

    const scoredCandidates = candidates.map((candidate) => ({
      ...candidate,
      score: placementScore(candidate.box, regions, frameViewport)
    }));

    const visibleSafeCandidates = scoredCandidates
      .filter((candidate) => !candidate.hidden && candidate.score.hardOverlapArea === 0)
      .sort((first, second) => {
        if (first.score.softOverlapArea !== second.score.softOverlapArea) {
          return first.score.softOverlapArea - second.score.softOverlapArea;
        }

        return first.rank - second.rank;
      });

    if (visibleSafeCandidates.length > 0) {
      return { box: visibleSafeCandidates[0].box, hidden: false };
    }

    const surface = commerceSurfaceForRegions(regions);

    if (!isOpen && (surface === "cart" || surface === "checkout")) {
      return { box: baseBox, hidden: true };
    }

    const fallback = scoredCandidates.sort((first, second) => {
      if (first.score.protectedOverlapArea !== second.score.protectedOverlapArea) {
        return first.score.protectedOverlapArea - second.score.protectedOverlapArea;
      }

      if (first.score.hardOverlapArea !== second.score.hardOverlapArea) {
        return first.score.hardOverlapArea - second.score.hardOverlapArea;
      }

      if (first.score.softOverlapArea !== second.score.softOverlapArea) {
        return first.score.softOverlapArea - second.score.softOverlapArea;
      }

      return first.rank - second.rank;
    })[0];

    return { box: fallback.box, hidden: false };
  };

  const applyFrameBox = (payload: {
    open?: boolean | null;
    position?: string | null;
    mode?: string | null;
    zIndex?: number | string | null;
  } = {}) => {
    const isOpen = payload.open === true || (payload.open == null && currentOpen);
    currentOpen = isOpen;
    currentPosition = payload.position || currentPosition;
    currentMode = payload.mode || (isOpen ? "open" : currentMode);
    const frameViewport = viewport();
    const margin = 16;
    const gutter = frameViewport.layout === "phone" ? 8 : margin;
    const motion = window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches === true
      ? "none"
      : "width 210ms cubic-bezier(0.2, 0.8, 0.2, 1), height 210ms cubic-bezier(0.2, 0.8, 0.2, 1)";

    container.style.transition = frameViewport.layout === "desktop" ? motion : "none";
    container.style.zIndex = String(payload.zIndex || zIndex);
    container.style.maxWidth = "none";
    container.style.maxHeight = "none";

    let box: FrameBox = {
      width: 84,
      height: 84,
      bottom: gutter,
      top: null,
      left: null,
      right: gutter
    };

    if (frameViewport.layout === "phone" && isOpen) {
      const width = Math.max(240, frameViewport.width - gutter * 2);
      const heightRatio = frameViewport.height >= 620 ? 0.9 : 0.96;
      const availableHeight = Math.max(120, frameViewport.height - gutter * 2);
      const preferredHeight = Math.max(120, Math.round(frameViewport.height * heightRatio));
      const height = Math.min(
        availableHeight,
        preferredHeight
      );

      box = { width, height, bottom: gutter, left: gutter, right: gutter };
    } else {
      const side = currentPosition === "bottom_left" ? { left: gutter, right: null } : { left: null, right: gutter };

      if (isOpen) {
        box = {
          ...side,
          width: Math.min(410, Math.max(320, frameViewport.width - gutter * 2)),
          height: Math.min(680, Math.max(500, frameViewport.height - gutter * 2)),
          bottom: gutter
        };
      } else if (currentMode === "expanded" && frameViewport.layout === "desktop") {
        box = { ...side, width: 236, height: 84, bottom: gutter };
      } else {
        box = { ...side, width: 84, height: 84, bottom: gutter };
      }
    }

    const isCompactLauncher = !isOpen && currentMode === "compact";
    const placement = usesCompactHidePolicy
      ? chooseCompactHidePlacement(box, frameViewport, isCompactLauncher)
      : usesStablePlacement
        ? chooseStablePlacement(box, frameViewport, gutter, isOpen)
        : { box: applyClearance(box, frameViewport, gutter), hidden: false };

    box = placement.box;

    container.style.left = box.left == null ? "auto" : `${box.left}px`;
    container.style.right = box.right == null ? "auto" : `${box.right}px`;
    container.style.top = box.top == null ? "auto" : `${box.top}px`;
    container.style.bottom = box.top == null ? `${box.bottom}px` : "auto";
    container.style.width = `${box.width}px`;
    container.style.height = `${box.height}px`;
    container.style.visibility = placement.hidden ? "hidden" : "visible";
    container.style.pointerEvents = placement.hidden ? "none" : "auto";

    if (currentHidden !== placement.hidden) {
      currentHidden = placement.hidden;
      postToFrame({ type: "aapv:visibility", visible: !currentHidden });
    }
  };

  const postToFrame = (message) => {
    if (iframe.contentWindow) {
      iframe.contentWindow.postMessage(message, platformOrigin);
    }
  };

  const handleMessage = (event) => {
    if (event.origin !== platformOrigin || event.source !== iframe.contentWindow) {
      return;
    }

    const data = event.data || {};

    if (data.type === "aapv:ready") {
      postToFrame({
        type: "aapv:init",
        widgetKind,
        tenantPublicId,
        organizationPublicId,
        assistantPublicId,
        widgetToken,
        ...pageContext(),
        parentViewport: viewport(),
        frameVisible: !currentHidden
      });
      postViewport();
    }

    if (data.type === "aapv:resize") {
      applyFrameBox(data);
    }
  };

  const scheduleFrameBox = (notifyViewport = false) => {
    shouldPostViewport = shouldPostViewport || notifyViewport;

    if (frameBoxScheduled) {
      return;
    }

    frameBoxScheduled = true;

    window.requestAnimationFrame(() => {
      frameBoxScheduled = false;
      applyFrameBox({ open: currentOpen, position: currentPosition, mode: currentMode });

      if (shouldPostViewport) {
        shouldPostViewport = false;
        postViewport();
      }
    });
  };

  const handleResize = () => {
    scheduleFrameBox(true);
  };

  const handleScroll = () => {
    scheduleFrameBox(false);
  };

  window.addEventListener("message", handleMessage);
  window.addEventListener("resize", handleResize);
  window.addEventListener("scroll", handleScroll, { passive: true });

  window.visualViewport?.addEventListener("resize", handleResize);
  window.visualViewport?.addEventListener("scroll", handleScroll);

  if (clearanceSelector || protectedContentSelector) {
    mutationObserver = new MutationObserver(() => {
      scheduleFrameBox(false);
    });
    mutationObserver.observe(document.body, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: [
        "class",
        "style",
        "hidden",
        "data-agentic-assistant-platform-clearance-priority",
        "data-agentic-assistant-platform-clearance-target",
        "data-agentic-assistant-platform-protected-content"
      ]
    });
  }

  applyFrameBox({ open: currentOpen, position: currentPosition, mode: currentMode });

  const refreshPageContext = () => {
    window.requestAnimationFrame(() => {
      scheduleFrameBox(true);
      postPageContext();
    });
  };

  const patchHistory = () => {
    if (window.__AgenticAssistantPlatformVeHistoryPatched) {
      return;
    }

    window.__AgenticAssistantPlatformVeHistoryPatched = true;

    ["pushState", "replaceState"].forEach((method) => {
      const original = window.history[method];
      window.history[method] = function patchedHistoryMethod(...args) {
        const result = original.apply(this, args);
        window.dispatchEvent(new Event(LOCATION_EVENT));
        return result;
      };
    });
  };

  patchHistory();
  window.addEventListener(LOCATION_EVENT, refreshPageContext);
  window.addEventListener("popstate", refreshPageContext);
  window.addEventListener("hashchange", refreshPageContext);
  document.addEventListener("turbo:load", refreshPageContext);
  document.addEventListener("turbo:render", refreshPageContext);

  window.AgenticAssistantPlatformVeWidget = {
    matches(config: Partial<LoaderConfig> = {}) {
      return (
        (config.widgetKind || "tenant") === widgetKind &&
        config.tenantPublicId === tenantPublicId &&
        (config.organizationPublicId || "") === organizationPublicId &&
        (config.assistantPublicId || "") === assistantPublicId &&
        config.widgetToken === widgetToken &&
        config.platformOrigin === platformOrigin &&
        config.framePath === framePath
      );
    },
    isMounted() {
      return document.body.contains(container);
    },
    refresh() {
      refreshPageContext();
    },
    open() {
      postToFrame({ type: "aapv:open" });
    },
    close() {
      postToFrame({ type: "aapv:close" });
    },
    destroy() {
      window.removeEventListener("message", handleMessage);
      window.removeEventListener("resize", handleResize);
      window.removeEventListener("scroll", handleScroll);
      window.visualViewport?.removeEventListener("resize", handleResize);
      window.visualViewport?.removeEventListener("scroll", handleScroll);
      window.removeEventListener(LOCATION_EVENT, refreshPageContext);
      window.removeEventListener("popstate", refreshPageContext);
      window.removeEventListener("hashchange", refreshPageContext);
      document.removeEventListener("turbo:load", refreshPageContext);
      document.removeEventListener("turbo:render", refreshPageContext);
      mutationObserver?.disconnect();
      container.remove();
      if (window.AgenticAssistantPlatformVeWidget === this) {
        window.AgenticAssistantPlatformVeWidget = null;
      }
    }
  };
})();
