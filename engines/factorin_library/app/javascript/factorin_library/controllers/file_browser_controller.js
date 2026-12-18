import { Controller } from "@hotwired/stimulus"
import { loadingSpinnerHTML } from "factorin_library/templates/loading_spinner"
import { navigateFrameElement } from "factorin_library/turbo_streams"

// Per-node interactions for FileBrowser::NodeComponent.
//
// selectFile — navigates the clicked file into this shell's preview Turbo Frame.
//
//   Uses frame.src (not Turbo.visit) so the sidebar DOM is never touched.
//   Turbo Drive would briefly remove the data-turbo-permanent sidebar during page transfer,
//   firing disconnect()+connect() on every file-browser controller — causing 5-7 second
//   delays in large libraries.
//
//   File browser links carry data-turbo-frame so Turbo's LinkPrefetchObserver includes the
//   Turbo-Frame header in hover-prefetch requests. The server then returns a lean turbo_frame
//   layout (~2 KB) instead of the full page (~7 MB).
//
// toggle — folder area: pass link clicks through, otherwise toggle <details>.
//   Uses DOM-relative traversal (not getElementById) to find the sibling <details>
//   so same-named folders at different depths in snapshot/skill trees never conflict.
//
// folderRow / rootRow — a folder's row, which sits beside its <details> rather
//   than in a <summary> (see NodeComponent's template). On the row, connect
//   keeps the caret button's aria-expanded in step with the folder, however it
//   was opened: a click, sidebar_nav restoring it, or a drop landing in it.

export default class extends Controller {
  connect() {
    if (!this.element.classList.contains("file-browser-folder-row")) return

    this.folderDetails = this.#details()
    this.caret = this.element.querySelector("button[data-caret]")
    if (!this.folderDetails || !this.caret) return

    this.syncCaret = () => this.caret.setAttribute("aria-expanded", String(this.folderDetails.open))
    this.folderDetails.addEventListener("toggle", this.syncCaret)
    this.syncCaret()
  }

  disconnect() {
    this.folderDetails?.removeEventListener("toggle", this.syncCaret)
  }

  selectFile(event) {
    event.preventDefault()
    const { path, targetFrame } = event.params
    this.preview(path, targetFrame)
  }

  // Open a path in this shell's preview frame, the way clicking a file does:
  // frame.src, never Turbo.visit. A Drive visit briefly removes the
  // data-turbo-permanent sidebar during page transfer, firing
  // disconnect()+connect() on every file-browser controller — 5-7 seconds in a
  // large library, and the tree loses its scroll position and open folders on
  // the way. Folders go through here too.
  //
  // Resolve the frame WITHIN this shell. The same shell (and its
  // "shell_preview" frame) can be rendered twice on one page — once inline and
  // once inside the resource modal — so a global getElementById would target
  // the first (wrong) frame and the click would silently preview into the
  // hidden one. With no frame to find, fall back to a full visit rather than
  // swallowing the click.
  preview(path, targetFrame) {
    this.element.dispatchEvent(new CustomEvent("file-browser:select", {
      detail: { path }, bubbles: true
    }))

    const shell = this.element.closest('[data-component="browser-shell"]')
    const frame = targetFrame
      ? shell?.querySelector(`#${CSS.escape(targetFrame)}`) || document.getElementById(targetFrame)
      : null
    if (!frame) return this.visit(path)

    frame.innerHTML = loadingSpinnerHTML()
    navigateFrameElement(frame, path)
  }

  visit(path) {
    if (window.Turbo) {
      window.Turbo.visit(path)
    } else {
      window.location.href = path
    }
  }

  toggle(event) {
    if (event.target.closest("a")) return
    event.stopPropagation()
    const details = this.#details()
    if (details) details.open = !details.open
  }

  // A folder row has two targets. The caret opens the folder where it is; the
  // name opens the folder's own page, which is where its license and its
  // other settings live. Anywhere else on the row — the
  // badge, the empty space after the name — reads as the folder itself, so it
  // opens it. The click stops here: the row sits inside its parent's children
  // area, whose own toggle would otherwise close the parent.
  //
  // A modified click on the name (a new tab, a new window) is the browser's.
  folderRow(event) {
    event.stopPropagation()

    const link = event.target.closest("a[href]")
    if (link) {
      if (modified(event)) return
      event.preventDefault()
      this.preview(link.getAttribute("href"), link.dataset.turboFrame)
      return
    }

    const details = this.#details()
    if (details) details.open = !details.open
  }

  // A tree's root rows keep their caret but never collapse — the
  // tree below them is the whole point of the sidebar — while their labels link
  // to the folder's own page. The library root's page is a page rather than a
  // file, so this one really is a visit, not a preview in the frame.
  rootRow(event) {
    const link = event.target.closest("a[href]")
    if (!link || modified(event)) return

    event.preventDefault()
    this.visit(link.href)
  }

  // The <details> a folder's row and children area both sit beside.
  #details() {
    return this.element.parentElement?.querySelector(":scope > details")
  }
}

function modified(event) {
  return event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || event.button !== 0
}
