// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/agentic_assistant_platform_ve"
import topbar from "../vendor/topbar"

const themeStorageKey = "phx:theme"
const supportedThemes = new Set(["system", "light", "dark"])

const currentTheme = () => {
  const storedTheme = localStorage.getItem(themeStorageKey)
  return supportedThemes.has(storedTheme) ? storedTheme : "system"
}

const updateThemeControls = theme => {
  document.querySelectorAll("[data-phx-theme]").forEach(control => {
    control.setAttribute("aria-pressed", String(control.dataset.phxTheme === theme))
  })
}

const setTheme = value => {
  const theme = supportedThemes.has(value) ? value : "system"

  if (theme === "system") {
    localStorage.removeItem(themeStorageKey)
    document.documentElement.removeAttribute("data-theme")
  } else {
    localStorage.setItem(themeStorageKey, theme)
    document.documentElement.setAttribute("data-theme", theme)
  }

  updateThemeControls(theme)
}

setTheme(currentTheme())

window.addEventListener("storage", event => {
  if (event.key === themeStorageKey) setTheme(event.newValue || "system")
})

window.addEventListener("phx:set-theme", event => {
  const control = event.target.closest("[data-phx-theme]")
  setTheme(control?.dataset.phxTheme || "system")
})

window.addEventListener("phx:page-loading-stop", () => updateThemeControls(currentTheme()))

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

const copyText = async text => {
  if (!text) throw new Error("empty copy target")

  if (navigator.clipboard && window.isSecureContext) {
    try {
      await navigator.clipboard.writeText(text)
      return
    } catch (_error) {
      // Fall through to the textarea path for browser-test and locked-down admin contexts.
    }
  }

  const textarea = document.createElement("textarea")
  textarea.value = text
  textarea.setAttribute("readonly", "")
  textarea.style.position = "fixed"
  textarea.style.top = "-1000px"
  document.body.appendChild(textarea)
  textarea.select()
  const copied = document.execCommand("copy")
  textarea.remove()

  if (!copied) throw new Error("copy command rejected")
}

const copyStatusRegions = targetId =>
  Array.from(document.querySelectorAll("[data-copy-status-for]"))
    .filter(element => element.dataset.copyStatusFor === targetId)

const announceCopyStatus = (source, targetId, message) => {
  const localRegions = Array.from(
    source?.closest?.("[data-copy-control]")?.querySelectorAll?.("[data-copy-status]") || []
  )
  const regions = [...localRegions, ...copyStatusRegions(targetId)]
  const uniqueRegions = [...new Set(regions)]

  uniqueRegions.forEach(region => {
    region.textContent = ""
    window.requestAnimationFrame(() => {
      region.textContent = message
    })
  })
}

window.addEventListener("aapv:copy", event => {
  const targetId = event.detail?.target
  const target = targetId ? document.getElementById(targetId) : null
  const text = target?.innerText || target?.textContent || ""

  copyText(text)
    .then(() => announceCopyStatus(event.target, targetId, "Copied safe evidence."))
    .catch(() => announceCopyStatus(event.target, targetId, "Copy failed."))
})

window.addEventListener("change", event => {
  const select = event.target.closest?.("[data-admin-tenant-section-select]")
  if (!select) return

  const tenantRoot = select.dataset.tenantRoot
  const destination = new URL(select.value, window.location.origin)
  const tenantPath = tenantRoot && new URL(tenantRoot, window.location.origin).pathname
  const staysInTenant = tenantPath &&
    (destination.pathname === tenantPath || destination.pathname.startsWith(`${tenantPath}/`))

  if (destination.origin === window.location.origin && staysInTenant) {
    window.location.assign(`${destination.pathname}${destination.search}${destination.hash}`)
  }
})

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}
