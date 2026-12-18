import { Controller } from "@hotwired/stimulus"
import { computePosition, flip, shift, offset } from "@floating-ui/dom"
import { loadingSpinnerHTML } from "factorin_library/templates/loading_spinner"
import { fetchRequest } from "factorin_library/fetch_request"
import { navigateToFrame } from "factorin_library/turbo_streams"
import { clipboardIconElements } from "factorin_library/icons"

export default class extends Controller {
  static values = {
    // [{label, badge?, path, method, confirm?, requires?} | {label, method: "clipboard", clipboard_text}]
    items: Array
  }

  // What the viewer may not do to this row, when it is a file: {write, delete},
  // each the reason why. A file's row is drawn the same for every viewer, so
  // the folder holding it says this, on the list the row sits in
  // (FileBrowser::NodeComponent#file_refusals), and an item that `requires`
  // one of them is offered disabled with its reason.
  get refusals() {
    const json = this.element.parentElement?.dataset.fileRefusals
    return json ? JSON.parse(json) : {}
  }

  connect() {
    this.boundHideMenu = this.hideMenu.bind(this)
  }

  showMenu(event) {
    // The node under the cursor owns the right-click. Every node in a file tree
    // sits inside its ancestors' elements, so without this the event travels on
    // and an ancestor answers for a folder you did not point at — the library
    // root's menu appearing over a folder is what that looks like.
    event.stopPropagation()

    // A node that offers nothing suppresses the menu rather than passing the
    // event up. The browser's own menu is left alone: these nodes are links,
    // and "open in new tab" is a reasonable thing to want from one.
    if (this.itemsValue.length === 0) {
      this.closeAllMenus()
      return
    }

    event.preventDefault()

    // Close any existing context menus first
    this.closeAllMenus()

    // Create menu dynamically with TailwindCSS styling
    this.createMenu()

    // Position using Floating UI (already in importmap)
    this.positionMenu(event.clientX, event.clientY)

    // Close on outside click
    document.addEventListener('click', this.boundHideMenu)
  }

  closeAllMenus() {
    // Remove all existing context menus from the DOM
    document.querySelectorAll('.context-menu').forEach(menu => menu.remove())
  }

  createMenu() {
    const menu = document.createElement('div')
    const insideDialog = !!this.element.closest('dialog')
    // The menu is as wide as its longest command and no wider: a fixed width
    // would wrap "Copy markdown link" onto two lines, and a command that has to be
    // read over two lines is a command you have to read twice. min-w keeps the
    // short menus from collapsing to the width of "Delete".
    menu.className = `context-menu ${insideDialog ? 'fixed' : 'absolute'} bg-card shadow-floating rounded-sm z-50 w-max min-w-40`

    const refusals = this.refusals
    this.itemsValue.forEach(offered => {
      const refusal = offered.requires && refusals[offered.requires]
      const item = refusal ? { ...offered, disabled: true, disabled_reason: refusal } : offered

      const link = document.createElement('a')
      link.href = item.disabled ? '#' : (item.path || '#')
      link.className = item.disabled
        ? 'block whitespace-nowrap px-2 py-1 text-body-md no-underline cursor-not-allowed ' +
          'text-disabled-foreground'
        : 'block whitespace-nowrap px-2 py-1 text-body-md hover:bg-muted no-underline'
      link.textContent = item.label

      // What the command costs, not what it does: "New Workspace" reads as the
      // rest of the menu does, and the badge is what says it is a Cloud thing.
      // The classes are Ui::KindBadgeComponent's, sent with the item, so the
      // menu's badge is the same badge as everywhere else rather than a copy
      // that has to be kept in step.
      if (item.badge) {
        const badge = document.createElement('span')
        badge.className = item.badge_classes || ''
        badge.textContent = item.badge
        link.appendChild(badge)
      }

      // An action that cannot be taken here stays in the menu and says so.
      // Removing it would make the menu change shape from one node to the next, and
      // a row that is simply absent answers no question; a grayed one with a
      // reason answers "why can I not do this here".
      //
      // No listener at all is not enough — the anchor would still follow its
      // href — so the click is swallowed and the menu left up long enough to
      // read the reason.
      if (item.disabled) {
        link.setAttribute('aria-disabled', 'true')
        if (item.disabled_reason) link.title = item.disabled_reason
        link.addEventListener('click', (event) => {
          event.preventDefault()
          event.stopPropagation()
        })
        menu.appendChild(link)
        return
      }

      const method = (item.method || '').toLowerCase()

      if (method === 'clipboard') {
        // The copy is clipboard_controller's — one behavior for every copy
        // affordance, "Copied" flash included. Stimulus connects it as soon as
        // the menu lands in the DOM. This listener only keeps the menu up long
        // enough for the flash to show: without stopPropagation the
        // document-level click listener would tear the menu down first.
        link.dataset.controller = 'clipboard'
        link.dataset.clipboardText = item.clipboard_text == null ? '' : String(item.clipboard_text)
        link.dataset.clipboardResetAfterValue = '800'
        // A copy glyph after the label that turns into a check mark while
        // "Copied" shows, the same two icons a server-rendered copy row draws.
        link.classList.add('flex', 'items-center', 'justify-between', 'gap-x-3')
        link.classList.remove('block')
        link.append(...clipboardIconElements())
        link.addEventListener('click', (event) => {
          event.preventDefault()
          event.stopPropagation()
          setTimeout(() => this.hideMenu(), 800)
        })
      } else if (item.method && method !== 'get') {
        link.addEventListener('click', (event) => {
          event.preventDefault()
          fetchRequest(item.path, {
            method: item.method,
            confirm: item.confirm,
            navigateTo: item.navigate_to,
            navigateFrame: item.navigate_frame
          })
        })
      } else {
        // A GET item is a plain link. No producer puts a confirm on one — a
        // frame navigation below bypasses Turbo's link handling, so
        // data-turbo-confirm could not fire on it anyway.
        if (item.target_frame) {
          link.dataset.turboFrame = item.target_frame
          link.addEventListener('click', (event) => {
            event.preventDefault()
            const frame = document.getElementById(item.target_frame)
            if (frame) frame.innerHTML = loadingSpinnerHTML()
            navigateToFrame(item.target_frame, link.href)
          })
        }
      }

      menu.appendChild(link)
    })

    const container = this.element.closest('dialog') || document.body
    container.appendChild(menu)
    this.menuElement = menu
  }

  async positionMenu(x, y) {
    const virtualElement = {
      getBoundingClientRect: () => ({
        width: 0, height: 0,
        x, y, top: y, left: x, right: x, bottom: y
      })
    }

    const {x: finalX, y: finalY} = await computePosition(
      virtualElement,
      this.menuElement,
      {placement: 'bottom-start', middleware: [offset(2), flip(), shift({padding: 5})]}
    )

    Object.assign(this.menuElement.style, {
      left: `${finalX}px`,
      top: `${finalY}px`
    })
  }

  hideMenu() {
    this.menuElement?.remove()
    this.menuElement = null
    document.removeEventListener('click', this.boundHideMenu)
  }
}
