import { Controller } from "@hotwired/stimulus"
import { readSetting, writeSetting, removeSetting } from "factorin_library/storage"

// A column beside the page (FileBrowser::SidebarComponent): collapse/expand
// toggle + draggable width on a desk, a drawer on a phone. The file browser's
// tree is the start column; a page may add an end column of its own.
//
// Both properties persist per-user in browser storage (see factorin_library/storage), under
// the key value ("sidebar" by default), so a column reopens the way the user left it while
// navigating within the app:
//
//   <key>:collapsed  "true" | "false"   — set by the toggle. Default (unset) is expanded.
//   <key>:width      "<percent>"         — set by dragging the resize handle.
//                                          Default (unset) is the width value, 30%.
//
// Persistence is scoped to a Turbo session. On a bare (non-Turbo) page load the
// stored collapsed choice is cleared so the server's default_closed intent
// (file_browser_closed, rendered as the .collapsed/.expanded class) wins again —
// see `connectedKeys` and connect(). Turbo Drive visits keep the in-session choice.
//
// On a phone the <aside> is hidden and the sidebar opens as a drawer, a <dialog>
// that borrows the sidebar's body while it is open and hands it back when it
// closes, so the body (a tree, its frame and its stream) exists once on the
// page. The resize handle is desktop-only.
//
//   <div data-controller="sidebar-toggle" data-sidebar-toggle-key-value="sidebar"
//        data-sidebar-toggle-side-value="start">
//     <aside data-sidebar-toggle-target="sidebar">
//       <div data-sidebar-toggle-target="home"><div data-sidebar-toggle-target="body">…</div></div>
//     </aside>
//     <button data-action="sidebar-toggle#openDrawer">…</button>
//     <dialog data-sidebar-toggle-target="drawer"
//             data-action="click->sidebar-toggle#drawerBackdrop close->sidebar-toggle#drawerClosed">
//       <div data-sidebar-toggle-target="drawerBody"></div>
//     </dialog>
//     <main data-sidebar-toggle-target="main">…</main>
//   </div>
const DEFAULT_WIDTH = 30
const MIN_WIDTH = 15
const MAX_WIDTH = 60
const COLLAPSED_WIDTH = "2rem"

// The keys whose first connect after a real document load has happened. This
// module is evaluated once per bare page load and reused across Turbo Drive
// visits (which don't reload scripts), so a key is added on its column's first
// connect and stays for every subsequent Turbo navigation.
const connectedKeys = new Set()

export default class extends Controller {
  static targets = ["sidebar", "main", "handle", "home", "body", "drawer", "drawerBody"]
  static values = {
    key: { type: String, default: "sidebar" },
    side: { type: String, default: "start" },
    width: { type: Number, default: DEFAULT_WIDTH }
  }

  connect() {
    if (!this.hasSidebarTarget) return
    const el = this.sidebarTarget

    el.style.transition = "none"

    // On a bare (non-Turbo) page load, drop the persisted choice so the server's
    // default_closed intent (the .collapsed/.expanded class) takes over. Turbo
    // Drive visits skip this and keep whatever the user toggled this session.
    if (!connectedKeys.has(this.keyValue)) removeSetting(this.#setting("collapsed"))
    connectedKeys.add(this.keyValue)

    // Priority: stored user choice > server-rendered class default.
    const stored = readSetting(this.#setting("collapsed"))
    const shouldCollapse = stored === null
      ? el.classList.contains("collapsed")
      : stored === "true"

    shouldCollapse ? this.collapse() : this.expand()

    // Re-enable transitions after the initial layout settles.
    requestAnimationFrame(() => requestAnimationFrame(() => {
      el.style.transition = ""
    }))
  }

  disconnect() {
    // A drawer left open is cached open by Turbo and comes back as a modal
    // over whatever page the person navigated to.
    if (this.hasDrawerTarget && this.drawerTarget.open) this.drawerTarget.close()
  }

  // --- The drawer, on a phone --------------------------------------------------

  openDrawer(event) {
    event?.preventDefault()
    if (!this.hasDrawerTarget || this.drawerTarget.open) return

    if (this.hasBodyTarget && this.hasDrawerBodyTarget) this.drawerBodyTarget.append(this.bodyTarget)
    this.drawerTarget.showModal()
  }

  closeDrawer(event) {
    event?.preventDefault()
    if (this.hasDrawerTarget && this.drawerTarget.open) this.drawerTarget.close()
  }

  // Close when the backdrop (the dialog element itself) is clicked, not its content.
  drawerBackdrop(event) {
    if (event.target === this.drawerTarget) this.drawerTarget.close()
  }

  // However it closed (a button, the backdrop, Escape), the body goes home.
  drawerClosed() {
    if (this.hasBodyTarget && this.hasHomeTarget && !this.homeTarget.contains(this.bodyTarget)) {
      this.homeTarget.append(this.bodyTarget)
    }
  }

  toggle() {
    if (this.sidebarTarget.classList.contains("collapsed")) {
      this.expand()
      writeSetting(this.#setting("collapsed"), "false")
    } else {
      this.collapse()
      writeSetting(this.#setting("collapsed"), "true")
    }
  }

  expand() {
    const content = this.sidebarTarget.querySelector('.desktop-sidebar-content')

    this.sidebarTarget.classList.remove("collapsed")
    this.sidebarTarget.classList.add("expanded")
    this.sidebarTarget.style.width = this.#storedWidth()

    if (content) {
      content.style.display = "block"
    }
  }

  collapse() {
    const content = this.sidebarTarget.querySelector('.desktop-sidebar-content')

    this.sidebarTarget.classList.remove("expanded")
    this.sidebarTarget.classList.add("collapsed")
    this.sidebarTarget.style.width = COLLAPSED_WIDTH

    if (content) {
      content.style.display = "none"
    }
  }

  // --- Draggable width -----------------------------------------------------

  startResize(event) {
    // Primary button only; ignore when collapsed (handle is inert there).
    if (event.button !== 0) return
    if (this.sidebarTarget.classList.contains("collapsed")) return

    event.preventDefault()
    this.container = this.sidebarTarget.parentElement
    if (!this.container) return

    // Suppress the width transition and text selection while dragging.
    this.sidebarTarget.style.transition = "none"
    document.body.style.userSelect = "none"
    document.body.style.cursor = "col-resize"

    this.onMove = this.#resize.bind(this)
    this.onUp = this.#endResize.bind(this)
    window.addEventListener("pointermove", this.onMove)
    window.addEventListener("pointerup", this.onUp)
  }

  #resize(event) {
    if (!this.container) return
    const rect = this.container.getBoundingClientRect()
    // The start column grows from the container's left edge, the end one from its right.
    const extent = this.sideValue === "end" ? rect.right - event.clientX : event.clientX - rect.left
    let percent = (extent / rect.width) * 100
    percent = Math.min(MAX_WIDTH, Math.max(MIN_WIDTH, percent))
    this.currentWidth = percent
    this.sidebarTarget.style.width = `${percent}%`
  }

  #endResize() {
    window.removeEventListener("pointermove", this.onMove)
    window.removeEventListener("pointerup", this.onUp)
    document.body.style.userSelect = ""
    document.body.style.cursor = ""
    this.sidebarTarget.style.transition = ""

    if (this.currentWidth != null) {
      writeSetting(this.#setting("width"), this.currentWidth.toFixed(1))
    }
    this.container = null
    this.currentWidth = null
  }

  #storedWidth() {
    const value = parseFloat(readSetting(this.#setting("width")))
    if (!isNaN(value) && value >= MIN_WIDTH && value <= MAX_WIDTH) {
      return `${value}%`
    }
    return `${this.widthValue}%`
  }

  #setting(name) {
    return `${this.keyValue}:${name}`
  }
}
