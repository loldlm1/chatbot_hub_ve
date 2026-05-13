(() => {
  const SCRIPT_ATTR = "data-chatbot-hub-ve-loader";
  const CONTAINER_ID = "chv-widget-iframe-container";
  const API_NAME = "ChatbotHubVeWidget";
  const DEFAULT_Z_INDEX = 2147483000;
  const LOCATION_EVENT = "chv:location-change";

  const script = document.currentScript;

  if (!script || script.dataset.loaded === "true") {
    return;
  }

  script.dataset.loaded = "true";
  script.setAttribute(SCRIPT_ATTR, "true");

  const tenantPublicId = (script.dataset.tenantPublicId || "").trim();
  const widgetToken = (script.dataset.widgetToken || "").trim();
  const hubOrigin = script.dataset.hubOrigin || new URL(script.src, window.location.href).origin;
  const framePath = script.dataset.framePath || "/widget/v1/frame";
  const zIndex = Number.parseInt(script.dataset.zIndex || "", 10) || DEFAULT_Z_INDEX;

  if (!tenantPublicId || !widgetToken) {
    return;
  }

  const previous = window[API_NAME];
  if (
    previous &&
    typeof previous.matches === "function" &&
    previous.matches({ tenantPublicId, widgetToken, hubOrigin, framePath }) &&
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
  iframe.src = `${hubOrigin}${framePath}?tenant_public_id=${encodeURIComponent(tenantPublicId)}`;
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

  const viewport = () => {
    const visual = window.visualViewport;
    const width = Math.round(visual?.width || window.innerWidth || document.documentElement.clientWidth || 1024);
    const height = Math.round(visual?.height || window.innerHeight || document.documentElement.clientHeight || 768);
    const layout = width <= 520 ? "phone" : width <= 900 ? "tablet" : "desktop";
    const canHover = window.matchMedia?.("(hover: hover) and (pointer: fine)")?.matches === true;

    return { width, height, layout, canHover };
  };

  const pageContext = () => ({
    parentUrl: window.location.href,
    pageTitle: document.title || ""
  });

  const postViewport = () => {
    postToFrame({ type: "chv:viewport", viewport: viewport() });
  };

  const postPageContext = () => {
    postToFrame({ type: "chv:page", ...pageContext(), parentViewport: viewport() });
  };

  const applyFrameBox = (payload = {}) => {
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
    container.style.left = "auto";
    container.style.right = "auto";
    container.style.bottom = `${gutter}px`;
    container.style.maxWidth = "none";
    container.style.maxHeight = "none";

    if (frameViewport.layout === "phone" && isOpen) {
      const width = Math.max(240, frameViewport.width - gutter * 2);
      const heightRatio = frameViewport.height >= 620 ? 0.9 : 0.96;
      const availableHeight = Math.max(120, frameViewport.height - gutter * 2);
      const preferredHeight = Math.max(120, Math.round(frameViewport.height * heightRatio));
      const height = Math.min(
        availableHeight,
        preferredHeight
      );

      container.style.width = `${width}px`;
      container.style.height = `${height}px`;
      container.style.left = `${gutter}px`;
      container.style.right = `${gutter}px`;
      container.style.bottom = `${gutter}px`;
      return;
    }

    if (currentPosition === "bottom_left") {
      container.style.left = `${gutter}px`;
    } else {
      container.style.right = `${gutter}px`;
    }

    if (isOpen) {
      const width = Math.min(410, Math.max(320, frameViewport.width - gutter * 2));
      const height = Math.min(680, Math.max(500, frameViewport.height - gutter * 2));
      container.style.width = `${width}px`;
      container.style.height = `${height}px`;
    } else if (currentMode === "expanded" && frameViewport.layout === "desktop") {
      container.style.width = "236px";
      container.style.height = "84px";
    } else {
      container.style.width = "84px";
      container.style.height = "84px";
    }
  };

  const postToFrame = (message) => {
    if (iframe.contentWindow) {
      iframe.contentWindow.postMessage(message, hubOrigin);
    }
  };

  const handleMessage = (event) => {
    if (event.origin !== hubOrigin || event.source !== iframe.contentWindow) {
      return;
    }

    const data = event.data || {};

    if (data.type === "chv:ready") {
      postToFrame({
        type: "chv:init",
        tenantPublicId,
        widgetToken,
        ...pageContext(),
        parentViewport: viewport()
      });
      postViewport();
    }

    if (data.type === "chv:resize") {
      applyFrameBox(data);
    }
  };

  window.addEventListener("message", handleMessage);
  window.addEventListener("resize", () => {
    applyFrameBox({ open: currentOpen, position: currentPosition, mode: currentMode });
    postViewport();
  });

  window.visualViewport?.addEventListener("resize", () => {
    applyFrameBox({ open: currentOpen, position: currentPosition, mode: currentMode });
    postViewport();
  });

  const refreshPageContext = () => {
    window.requestAnimationFrame(() => {
      postPageContext();
      postViewport();
    });
  };

  const patchHistory = () => {
    if (window.__ChatbotHubVeHistoryPatched) {
      return;
    }

    window.__ChatbotHubVeHistoryPatched = true;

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

  window[API_NAME] = {
    matches(config = {}) {
      return (
        config.tenantPublicId === tenantPublicId &&
        config.widgetToken === widgetToken &&
        config.hubOrigin === hubOrigin &&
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
      postToFrame({ type: "chv:open" });
    },
    close() {
      postToFrame({ type: "chv:close" });
    },
    destroy() {
      window.removeEventListener("message", handleMessage);
      window.removeEventListener(LOCATION_EVENT, refreshPageContext);
      window.removeEventListener("popstate", refreshPageContext);
      window.removeEventListener("hashchange", refreshPageContext);
      document.removeEventListener("turbo:load", refreshPageContext);
      document.removeEventListener("turbo:render", refreshPageContext);
      container.remove();
      if (window[API_NAME] === this) {
        window[API_NAME] = null;
      }
    }
  };
})();
