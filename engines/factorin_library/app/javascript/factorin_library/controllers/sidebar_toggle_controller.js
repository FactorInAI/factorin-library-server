import { Controller } from "@hotwired/stimulus"
import { readSetting, writeSetting, removeSetting } from "factorin_library/storage"

// Desktop file-browser sidebar: collapse/expand toggle + draggable width.
//
// Both properties persist per-user in browser storage (see factorin_library/storage) so the sidebar
// reopens the way the user left it while navigating within the app:
//
//   sidebar:collapsed  "true" | "false"   — set by the hamburger ("menu bars") toggle.
//                                            Default (unset) is expanded.
//   sidebar:width      "<percent>"         — set by dragging the resize handle.
//                                            Default (unset) is 30%.
//
// Persistence is scoped to a Turbo session. On a bare (non-Turbo) page load the
// stored collapsed choice is cleared so the server's default_closed intent
// (file_browser_closed, rendered as the .collapsed/.expanded class) wins again —
// see `bareLoad` and connect(). Turbo Drive visits keep the in-session choice.
//
// On a phone the <aside> is hidden and the sidebar opens as a drawer, a <dialog>
// that borrows the sidebar's body while it is open and hands it back when it
// closes, so the body (a tree, its frame and its stream) exists once on the
// page. The resize handle is desktop-only.
//
//   <div data-controller="sidebar-toggle">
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

// True only for the first connect after a real document load. This module is
// evaluated once per bare page load and reused across Turbo Drive visits (which
// don't reload scripts), so it flips to false after the initial connect and
// stays false for every subsequent Turbo navigation.
let bareLoad = true

export default class extends Controller {
  static targets = ["sidebar", "main", "handle", "home", "body", "drawer", "drawerBody"]

  connect() {
    if (!this.hasSidebarTarget) return
    const el = this.sidebarTarget

    el.style.transition = "none"

    // On a bare (non-Turbo) page load, drop the persisted choice so the server's
    // default_closed intent (the .collapsed/.expanded class) takes over. Turbo
    // Drive visits skip this and keep whatever the user toggled this session.
    if (bareLoad) removeSetting("sidebar:collapsed")
    bareLoad = false

    // Priority: stored user choice > server-rendered class default.
    const stored = readSetting("sidebar:collapsed")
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
      writeSetting("sidebar:collapsed", "false")
    } else {
      this.collapse()
      writeSetting("sidebar:collapsed", "true")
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
    let percent = ((event.clientX - rect.left) / rect.width) * 100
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
      writeSetting("sidebar:width", this.currentWidth.toFixed(1))
    }
    this.container = null
    this.currentWidth = null
  }

  #storedWidth() {
    const value = parseFloat(readSetting("sidebar:width"))
    if (!isNaN(value) && value >= MIN_WIDTH && value <= MAX_WIDTH) {
      return `${value}%`
    }
    return `${DEFAULT_WIDTH}%`
  }
}
