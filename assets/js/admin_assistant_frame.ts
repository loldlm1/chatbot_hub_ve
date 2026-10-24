/** Private admin frame. Authority lives on the servers; this bridge carries one-use proofs only. */
(() => {
  const root = document.querySelector<HTMLElement>("#admin-assistant");
  if (!root || window.parent === window) return;
  const parentOrigin = root.dataset.parentOrigin!;
  const integrationId = root.dataset.integrationId!;
  if (new URL(parentOrigin).protocol !== "https:") return;
  const instance = crypto.randomUUID();
  const el = <T extends HTMLElement = HTMLElement>(id: string) => document.getElementById(id) as T;
  const status = el("assistant-status"), messages = el("assistant-messages"), effects = el("assistant-effects");
  const input = el<HTMLTextAreaElement>("assistant-input"), send = el<HTMLButtonElement>("assistant-send");
  const cancel = el<HTMLButtonElement>("assistant-cancel"), consent = el<HTMLAnchorElement>("assistant-consent");
  const approvalPanel = el("assistant-approval"), confirm = el<HTMLButtonElement>("approval-confirm");
  const reviewed = el<HTMLInputElement>("approval-reviewed"), reject = el<HTMLButtonElement>("approval-reject");
  const traceButton = el<HTMLButtonElement>("assistant-traces"), tracePanel = el("assistant-trace-panel");
  const controllers = new Set<AbortController>(), traceControllers = new Set<AbortController>();
  let traceEpoch = 0;
  let pendingIntent: {id: string; message: string} | null = null;
  let token = "", conversation = "", run = "", expiry = 0, epoch = 0, timer = 0;
  let stopped = false, bootstrapping = false, renewing = false, sending = false, deciding = false;
  let approval: {id: string; action_digest: string; expires_at: string} | null = null;
  let shownMessages = "", shownEffects = "";
  const terminal = new Set(["completed", "failed", "cancelled", "expired", "unavailable"]);
  const post = (type: string, data: Record<string, string> = {}) => window.parent.postMessage({...data, type, version: 1, instance_id: instance}, parentOrigin);
  const report = (text: string) => { status.textContent = text; };
  const text = (tag: string, value: unknown) => { const node = document.createElement(tag); node.textContent = String(value ?? ""); node.className = "whitespace-pre-wrap break-words"; return node; };
  const button = (label: string, action: () => void) => { const node = document.createElement("button"); node.type = "button"; node.className = "btn btn-outline btn-sm"; node.textContent = label; node.addEventListener("click", action); return node; };
  const deny = () => {
    input.disabled = send.disabled = cancel.disabled = true;
    messages.replaceChildren(); tracePanel.replaceChildren(); effects.replaceChildren();
    shownMessages = shownEffects = ""; approval = null; pendingIntent = null; deciding = false;
    approvalPanel.hidden = true; traceButton.hidden = true; input.value = ""; reviewed.checked = false;
    confirm.disabled = reject.disabled = true;
    el("approval-preview").replaceChildren(); el("approval-expiry").replaceChildren();
    consent.hidden = true; consent.removeAttribute("href");
  };
  const abort = () => { epoch++; window.clearTimeout(timer); controllers.forEach(c => c.abort()); controllers.clear(); };
  async function request(path: string, method = "GET", body?: unknown) {
    const controller = new AbortController(), current = epoch, traceVersion = traceEpoch, isTrace = path.startsWith("/traces");
    controllers.add(controller); if (isTrace) traceControllers.add(controller);
    try {
      const response = await fetch(`/api/admin-assistant${path}`, {
        method, credentials: "omit", cache: "no-store", referrerPolicy: "no-referrer", signal: controller.signal,
        headers: {"accept": "application/json", ...(body === undefined ? {} : {"content-type": "application/json"}), ...(token ? {"authorization": `Bearer ${token}`} : {})},
        ...(body === undefined ? {} : {body: JSON.stringify(body)})
      });
      if (current !== epoch || stopped || (isTrace && traceVersion !== traceEpoch)) throw new DOMException("Stale request", "AbortError");
      const data = response.status === 204 ? {} : await response.json();
      if (current !== epoch || stopped || (isTrace && traceVersion !== traceEpoch)) throw new DOMException("Stale request", "AbortError");
      if (!response.ok) {
        if (response.status === 403 && isTrace && data.error === "trace_forbidden") {
          traceEpoch++; traceControllers.forEach(c => c.abort()); tracePanel.replaceChildren(); traceButton.hidden = true;
        } else if (response.status === 401 || response.status === 403) {
          abort(); deny(); askBootstrap();
        }
        throw new Error(typeof data.error === "string" ? data.error : "admin_unavailable");
      }
      return data;
    } finally { controllers.delete(controller); traceControllers.delete(controller); }
  }
  function askBootstrap() {
    if (stopped || renewing || bootstrapping) return;
    abort(); deny(); renewing = true; post("aapv-admin:bootstrap-required");
    report("Renueva tu conexión desde el panel para continuar.");
  }
  async function bootstrap(assertion: string, nonce: string, managedConsent = false) {
    if (bootstrapping || stopped) return;
    bootstrapping = true; renewing = false; abort(); deny();
    try {
      const result = await request(token ? "/session/renew" : "/session", "POST", {integration_id: integrationId, assertion, nonce, parent_origin: parentOrigin});
      if (typeof result.session_token !== "string" || !result.session_token.startsWith("aapv_ast_") || !Number.isFinite(Date.parse(result.expires_at))) throw new Error("invalid_session");
      token = result.session_token; expiry = Date.parse(result.expires_at);
      consent.hidden = true; consent.removeAttribute("href");
      if (result.authorize_url) {
        const url = new URL(result.authorize_url);
        if (url.protocol !== "https:" || url.origin !== parentOrigin) throw new Error("invalid_consent");
        if (managedConsent) post("aapv-admin:consent-required", {authorize_url: url.href});
        else { consent.href = url.href; consent.hidden = false; }
        report("Autoriza tu cuenta de Spree para usar las herramientas disponibles.");
      }
      schedule(0);
    } catch (error) { if (!isAbort(error)) report("No se pudo conectar. Revisa tus permisos nativos de Spree y renueva la conexión."); }
    finally { bootstrapping = false; }
  }
  const isAbort = (error: unknown) => error instanceof DOMException && error.name === "AbortError";
  function schedule(delay = 1800) { window.clearTimeout(timer); if (!stopped && !renewing) timer = window.setTimeout(tick, delay); }
  async function tick() {
    if (!token || stopped || bootstrapping || renewing) { schedule(); return; }
    try {
      if (Date.now() >= expiry - 45_000) { askBootstrap(); return; }
      const session = await request("/session");
      if (!session.connected) { schedule(); return; }
      consent.hidden = true; consent.removeAttribute("href");
      traceButton.hidden = session.trace_access !== true;
      if (traceButton.hidden) { traceEpoch++; traceControllers.forEach(c => c.abort()); tracePanel.replaceChildren(); }
      if (!conversation) conversation = (await request("/conversations", "POST")).conversation.id;
      const snapshot = await request(`/conversations/${encodeURIComponent(conversation)}`);
      if (pendingIntent && snapshot.messages.some((m: {id: string}) => m.id === pendingIntent?.id)) {
        if (input.value === pendingIntent.message) input.value = "";
        pendingIntent = null;
      }
      const key = JSON.stringify(snapshot.messages);
      if (key !== shownMessages) {
        messages.replaceChildren(...snapshot.messages.map((m: {role: string; content: string}) => {
          const row = document.createElement("li"); row.className = "rounded-lg border p-3";
          row.append(text("strong", m.role === "assistant" ? "Asistente" : "Tú"), text("p", m.content)); return row;
        })); shownMessages = key;
      }
      const active = snapshot.runs.find((r: {status: string}) => !terminal.has(r.status));
      run = active?.id || "";
      input.disabled = send.disabled = !!active || sending;
      cancel.disabled = !active || active.status === "blocked_unknown";
      report(active ? labels[active.status] || "Tarea en curso…" : labels[snapshot.runs[0]?.status] || "Listo. Puedes enviar un mensaje.");
      if (active?.approval?.status === "pending" && approval?.id !== active.approval.id) {
        const result = await request(`/approvals/${encodeURIComponent(active.approval.id)}`);
        approval = result.approval; deciding = false; reviewed.checked = false; confirm.disabled = true; reject.disabled = false;
        el("approval-preview").textContent = JSON.stringify({registro: result.approval.target, cambios: result.approval.changes, consecuencia: result.approval.consequence, identificador: result.approval.action_digest}, null, 2);
        el("approval-expiry").textContent = `Vence: ${new Date(result.approval.expires_at).toLocaleString("es")}`;
        approvalPanel.hidden = false;
      }
      if (!active?.approval || active.approval.status !== "pending") { approval = null; approvalPanel.hidden = true; }
      if (approval && Date.parse(approval.expires_at) <= Date.now()) { confirm.disabled = reject.disabled = true; report("La aprobación venció. Se requiere una nueva vista previa."); }
      const effectKey = JSON.stringify(active?.effects || []);
      if (shownEffects !== effectKey) {
        effects.replaceChildren();
        for (const effect of active?.effects || []) {
          const block = document.createElement("div");
          block.append(text("p", "Resultado incierto. La acción está bloqueada y no se repetirá automáticamente."), button("Consultar recibo nativo", () => reconcile(effect.id)));
          effects.append(block);
        } shownEffects = effectKey;
      }
    } catch (error) { if (!isAbort(error)) report("El servicio no está disponible o cambió tu autorización. Renueva la conexión."); }
    finally { if (!renewing) schedule(); }
  }
  const labels: Record<string, string> = {
    queued: "Tarea en cola…", running: "El asistente está trabajando…",
    awaiting_approval: "Esperando tu decisión sobre el cambio exacto.",
    blocked_unknown: "Cambio incierto: consulta el recibo nativo antes de continuar.",
    unavailable: "El servicio no está disponible o alcanzó un límite.",
    failed: "No se pudo completar la tarea. Puedes intentar otra consulta.",
    expired: "La tarea alcanzó su tiempo máximo. Puedes enviar otra consulta.",
    cancelled: "Se canceló la tarea. Puedes enviar otro mensaje."
  };
  async function reconcile(id: string) {
    try { await request(`/effects/${encodeURIComponent(id)}/reconcile`, "POST", {}); shownEffects = ""; schedule(0); }
    catch (error) { if (!isAbort(error)) report("No se pudo confirmar el resultado con tus permisos actuales. La acción sigue bloqueada."); }
  }
  async function decide(decision: "approve" | "reject") {
    if (!approval || deciding || (decision === "approve" && !reviewed.checked)) return;
    if (Date.parse(approval.expires_at) <= Date.now()) { confirm.disabled = reject.disabled = true; return; }
    deciding = true; confirm.disabled = reject.disabled = true;
    try { await request(`/approvals/${encodeURIComponent(approval.id)}/decision`, "POST", {decision, action_digest: approval.action_digest}); approval = null; approvalPanel.hidden = true; schedule(0); }
    catch (error) {
      if (!isAbort(error)) {
        approval = null; approvalPanel.hidden = true; reviewed.checked = false;
        report("No se confirmó la decisión. Se consultará el estado y la vista previa antes de habilitar otra decisión.");
        schedule(0);
      }
    }
  }
  reviewed.addEventListener("change", () => { confirm.disabled = !approval || !reviewed.checked || deciding || Date.parse(approval.expires_at) <= Date.now(); });
  confirm.addEventListener("click", () => decide("approve")); reject.addEventListener("click", () => decide("reject"));
  el("assistant-form").addEventListener("submit", async event => {
    event.preventDefault(); if (!conversation || run || sending || input.disabled || !input.value.trim()) return;
    const message = input.value;
    if (!pendingIntent || pendingIntent.message !== message) pendingIntent = {id: crypto.randomUUID(), message};
    const intent = pendingIntent;
    sending = true; send.disabled = input.disabled = true;
    try { await request(`/conversations/${encodeURIComponent(conversation)}/turns`, "POST", {message: intent.message, client_turn_id: intent.id}); pendingIntent = null; input.value = ""; schedule(0); }
    catch (error) { if (!isAbort(error)) report("No se pudo enviar. Actualiza el estado antes de intentar de nuevo."); }
    finally { sending = false; }
  });
  cancel.addEventListener("click", async () => {
    if (!run || cancel.disabled) return; cancel.disabled = true;
    try { await request(`/runs/${encodeURIComponent(run)}/cancel`, "POST", {}); schedule(0); }
    catch (error) { if (!isAbort(error)) report("No se pudo cancelar. Consulta el estado actual."); }
  });
  el("assistant-reconnect").addEventListener("click", () => { renewing = false; askBootstrap(); });
  traceButton.addEventListener("click", async () => {
    traceButton.disabled = true;
    try {
      const data = await request("/traces"); tracePanel.replaceChildren();
      for (const row of data.runs) tracePanel.append(button(`${row.profile} · ${row.status} · ${row.id}`, () => openTrace(row.id)));
      if (!data.runs.length) tracePanel.append(text("p", "No hay ejecuciones autorizadas para esta tienda."));
    } catch (error) { if (!isAbort(error)) { tracePanel.replaceChildren(); report("No tienes acceso actual al monitor de esta tienda."); } }
    finally { traceButton.disabled = false; }
  });
  async function openTrace(id: string) {
    try {
      const detail = (await request(`/traces/${encodeURIComponent(id)}`)).trace;
      tracePanel.replaceChildren(text("h2", `${detail.run.profile} · ${detail.run.status}`));
      tracePanel.append(text("p", `Duración: ${detail.run.duration_ms} ms · Llamadas: ${detail.run.provider_calls} · Herramientas: ${detail.run.tool_calls}`));
      for (const child of detail.children) {
        const node = document.createElement("details"); node.append(text("summary", `Investigación de lectura · ${child.status}`), text("p", child.id)); tracePanel.append(node);
      }
      for (const d of detail.dispatches) tracePanel.append(text("p", `${d.provider} / ${d.model} · ${d.status} · uso ${d.usage_source}: ${d.input_tokens ?? "sin dato"} / ${d.output_tokens ?? "sin dato"} · ${d.latency_ms ?? "?"} ms · reserva USDµ ${d.reserved_micros ?? "no aplica"}, real ${d.actual_micros ?? "sin dato"} (${d.allowance_status ?? "no aplica"})`));
      for (const a of detail.approvals) tracePanel.append(text("p", `Aprobación · ${a.status} · ${a.expires_at}`));
      for (const effect of detail.effects) tracePanel.append(text("p", `Resultado de cambio · ${effect.status} · ${effect.evidence_source ?? "sin recibo"}`));
      const list = document.createElement("ol"); list.className = "flex flex-col gap-2";
      for (const event of detail.events) {
        const row = document.createElement("li"); row.append(text("p", `${event.at} · ${event.kind} · ${event.data.name ?? ""} ${event.data.phase ?? event.data.status ?? ""}`));
        if (event.content_available) {
          const expand = button("Ver contenido filtrado", async () => {
            expand.disabled = true;
            try { const content = (await request(`/traces/${encodeURIComponent(id)}/content/${event.id}`)).content; row.append(text("p", content.truncated ? "Contenido filtrado y truncado" : "Contenido filtrado"), text("pre", JSON.stringify(content.body, null, 2))); expand.remove(); }
            catch (error) { if (!isAbort(error)) { row.replaceChildren(text("p", "Contenido vencido o acceso revocado.")); } }
          }); row.append(expand);
        } list.append(row);
      } tracePanel.append(list);
    } catch (error) { if (!isAbort(error)) { tracePanel.replaceChildren(); report("Esta ejecución no está disponible con tus permisos actuales."); } }
  }
  function disconnect() {
    if (stopped) return; const oldToken = token; stopped = true; token = ""; conversation = run = ""; abort(); deny();
    window.removeEventListener("message", receive); window.removeEventListener("pagehide", disconnect);
    if (oldToken) void fetch("/api/admin-assistant/session", {method: "DELETE", credentials: "omit", cache: "no-store", keepalive: true, headers: {authorization: `Bearer ${oldToken}`}}).catch(() => {});
  }
  function receive(event: MessageEvent) {
    if (stopped || event.origin !== parentOrigin || event.source !== window.parent) return;
    const d = event.data;
    if (!d || typeof d !== "object" || Array.isArray(d) || d.version !== 1 || d.instance_id !== instance) return;
    if (d.type === "aapv-admin:disconnect" && Object.keys(d).length === 3) { disconnect(); return; }
    const managed = Object.hasOwn(d, "consent_via_parent");
    if (d.type !== "aapv-admin:bootstrap" || Object.keys(d).length !== (managed ? 6 : 5) || (managed && typeof d.consent_via_parent !== "boolean") || typeof d.nonce !== "string" || !/^[A-Za-z0-9_-]{32,128}$/.test(d.nonce) || typeof d.assertion !== "string" || d.assertion.length > 16384 || d.assertion.length < 32) return;
    void bootstrap(d.assertion, d.nonce, d.consent_via_parent === true);
  }
  window.addEventListener("message", receive); window.addEventListener("pagehide", disconnect);
  post("aapv-admin:ready");
})();
