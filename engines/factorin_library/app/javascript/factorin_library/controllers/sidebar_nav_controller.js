import { Controller } from "@hotwired/stimulus"
import { readSetting, writeSetting } from "factorin_library/storage"

// Manages active-file highlighting and ancestor folder expansion for any file browser.
//
// Attached to every sidebar <aside> — both the permanent desktop sidebar and embedded
// file browsers a host draws on its own pages. Works in two modes:
//
//   turbo:load           — fires after Turbo Drive navigation; used by the permanent
//                          sidebar to stay in sync as the user navigates between files.
//                          Reads window.location.pathname as the active path.
//
//   turbo:frame-load     — the same, when the main pane loads a page by itself
//                          (a link followed from a note) or this sidebar's frame does.
//
//   file-browser:select  — custom event dispatched by FileBrowserController when the
//                          user clicks a file in a frame-only context (no URL change,
//                          no turbo:load). Path is carried in event.detail.path.
//
// On each trigger, _updateActive(path) highlights the matching file node and opens
// all ancestor <details> elements on the client, so the server renders the tree
// independent of the path, as fragment caching requires.
export default class extends Controller {
  connect() {
    // Tracks <details> we open/close programmatically so the toggle listener can
    // distinguish them from genuine user clicks (only the latter are persisted).
    // The toggle event fires asynchronously, so a Set outlives the synchronous
    // property set — a plain boolean flag would be reset before the event arrives.
    this._programmaticDetails = new Set()

    this.handleLoad = () => {
      // On Turbo Drive navigation the permanent <aside> preserves already-loaded content,
      // so turbo:frame-load never fires again: the active path is set here as well.
      this._restoreFolderStates()
      this._updateActive(window.location.pathname)
    }
    document.addEventListener("turbo:load", this.handleLoad)

    // The sidebar nav content is loaded inside a Turbo Frame (async). turbo:load fires
    // before the frame renders, so _updateActive runs on stale content. We also listen
    // for turbo:frame-load in the capture phase (it does not bubble) and re-run active
    // path detection when a frame inside this sidebar loads its new content, and
    // when the main pane does: a link followed from a page (a note's own links)
    // moves the address bar without a click in the tree.
    this.handleFrameLoad = (event) => {
      if (this.element.contains(event.target) || event.target.id === "main_content") {
        this._restoreFolderStates()
        this._updateActive(window.location.pathname)
      }
    }
    document.addEventListener("turbo:frame-load", this.handleFrameLoad, true)

    this.handleSelect = (e) => this._updateActive(e.detail.path)
    this.element.addEventListener("file-browser:select", this.handleSelect)

    // A right-click on the empty space below the tree opens the library
    // root's menu, as if on the root row: the space is the library's too, and
    // "New folder" is the thing you want from it. Every node answers its own
    // right-click and stops it there (context_menu#showMenu), so what reaches
    // the <aside> is a click no node took. A node with no menu at all — a
    // passage a custom member sees only to reach what a grant gives them — is
    // skipped on purpose: it offers nothing, and the root's menu is not its
    // answer.
    this.handleSurfaceMenu = (event) => {
      if (event.target.closest(".file-browser-folder, .file-browser-file")) return
      const root = this.element.querySelector(".file-browser-component > [data-controller~='context-menu']")
      if (!root) return
      this.application.getControllerForElementAndIdentifier(root, "context-menu")?.showMenu(event)
    }
    this.element.addEventListener("contextmenu", this.handleSurfaceMenu)

    // Promote deferred Stimulus controllers when a folder <details> is opened.
    // <details> toggle does not bubble, so capture phase is required.
    // Handles both user clicks and programmatic opens in _openAncestorFolders.
    this._handleDetailsToggle = (event) => {
      const details = event.target
      if (details.tagName !== "DETAILS") return

      if (details.open) this._activateDeferredControllers(details)

      // Persist genuine user toggles only. Programmatic opens (restore + the
      // always-open-ancestors rule) are consumed from the Set without persisting,
      // so the active item's ancestors never pollute the saved open/closed state.
      if (this._programmaticDetails.has(details)) {
        this._programmaticDetails.delete(details)
      } else {
        this._persistFolderState(details)
      }
    }
    this.element.addEventListener("toggle", this._handleDetailsToggle, true)

    this._restoreFolderStates()
    this._updateActive(window.location.pathname)
  }

  disconnect() {
    document.removeEventListener("turbo:load", this.handleLoad)
    document.removeEventListener("turbo:frame-load", this.handleFrameLoad, true)
    this.element.removeEventListener("toggle", this._handleDetailsToggle, true)
    this.element.removeEventListener("file-browser:select", this.handleSelect)
    this.element.removeEventListener("contextmenu", this.handleSurfaceMenu)
  }

  _updateActive(path) {
    if (!path) return

    // Clear all file-node highlights using the stable .file-browser-node marker class.
    // Avoids relying on data-controller which may still be data-deferred-controller
    // for nodes inside collapsed folders, causing traversal to overshoot to a folder.
    this.element
      .querySelectorAll(".file-browser-node")
      .forEach(el => el.classList.remove("is-selected"))

    // Search only within .file-browser-file to avoid matching folder links
    // (a tree root's link is a prefix of every file path under it and would
    // always match first otherwise).
    const match = Array.from(
      this.element.querySelectorAll(".file-browser-file a[href]")
    ).find(a => {
      const href = a.getAttribute("href")
      return path === href || path.startsWith(href + "/")
    })

    if (match) {
      const row = match.closest(".file-browser-node")
      row?.classList.add("is-selected")
      this._openAncestorFolders(match)
      this._revealInSidebar(row)
      return
    }

    // Skill folder nodes are not file links — their show page URL won't appear in
    // .file-browser-file a[href]. Each skill folder node carries a data-item-path
    // attribute (its show URL). When the current path matches exactly, open the
    // skill's own <details> and walk up to open ancestor folders (e.g. a
    // content_directory virtual folder for a slug like "test/test-skill").
    const folderEl = Array.from(
      this.element.querySelectorAll("[data-item-path]")
    ).find(el => el.dataset.itemPath === path)

    if (folderEl) {
      // Highlight its own row, not a descendant's: a folder whose page you are
      // on is "here" in the same sense an open file is.
      const row = folderEl.querySelector(":scope > div > .file-browser-folder-row .file-browser-node")
      row?.classList.add("is-selected")
      const ownDetails = folderEl.querySelector(":scope > div > details")
      if (ownDetails) this._setOpen(ownDetails, true)
      this._openAncestorFolders(folderEl)
      this._revealInSidebar(row)
    }
  }

  // Bring the marked row into view inside the sidebar's own scroll container.
  //
  // Saving a file re-renders the tree, and it comes back scrolled to the top —
  // so in a library big enough to scroll, the row you were just working on is
  // below the fold and the highlight marks something you cannot see.
  //
  // Scrolling the container rather than calling scrollIntoView is deliberate:
  // scrollIntoView walks every scrollable ancestor including the document, and
  // the page beside the sidebar has no business moving because a tree node was
  // selected. Runs after the ancestor folders are opened, since opening them is
  // what puts the row at its final offset.
  _revealInSidebar(row) {
    if (!row) return

    const container = this._scrollParent(row)
    if (!container) return

    const target = row.getBoundingClientRect()
    const view = container.getBoundingClientRect()
    if (target.top >= view.top && target.bottom <= view.bottom) return

    // Centered rather than nudged to an edge: a row flush against the top of the
    // pane reads as "the tree starts here", which it usually does not.
    container.scrollTop += (target.top - view.top) - (view.height - target.height) / 2
  }

  // The nearest ancestor that actually scrolls. Stops at <body>: if nothing
  // between here and there scrolls, there is nothing to reveal the row in and
  // moving the document is not the answer.
  _scrollParent(node) {
    let el = node.parentElement
    while (el && el !== document.body) {
      const overflow = getComputedStyle(el).overflowY
      if ((overflow === "auto" || overflow === "scroll") && el.scrollHeight > el.clientHeight) return el
      el = el.parentElement
    }
    return null
  }

  // Restore user-toggled folder open/closed states saved via factorin_library/storage. Runs
  // before _updateActive so the always-open-ancestors rule still wins over a
  // stored "closed" for folders containing the active item. Programmatic opens
  // here are not re-persisted (see _setOpen / the toggle listener).
  _restoreFolderStates() {
    this.element.querySelectorAll(".file-browser-folder[data-folder-key]").forEach(folderEl => {
      const stored = readSetting(`sidebar:folder:${folderEl.getAttribute("data-folder-key")}`)
      if (stored === null) return
      const details = folderEl.querySelector(":scope > div > details")
      if (details) this._setOpen(details, stored === "open")
    })
  }

  _persistFolderState(details) {
    const folderEl = details.closest(".file-browser-folder[data-folder-key]")
    const key = folderEl?.getAttribute("data-folder-key")
    if (!key) return
    writeSetting(`sidebar:folder:${key}`, details.open ? "open" : "closed")
  }

  // Open/close a <details> without it counting as a user toggle. The resulting
  // (async) toggle event is matched against _programmaticDetails and skipped.
  _setOpen(details, open) {
    if (!details || details.open === open) return
    this._programmaticDetails.add(details)
    details.open = open
  }

  // When a <details> is opened, promote any data-deferred-controller attributes
  // to data-controller within its children area. Stimulus's MutationObserver
  // picks up the new attributes immediately and initializes those controllers.
  //
  // The children-area div is always the next sibling of <details> inside the
  // inner wrapper (see FileBrowserNodeComponent template). querySelectorAll
  // covers the full subtree so opening a top-level folder activates all
  // controllers within it at once (a "prefetch" rather than level-by-level).
  _activateDeferredControllers(details) {
    const childrenArea = details.nextElementSibling
    if (!childrenArea) return

    const toPromote = []
    if (childrenArea.hasAttribute("data-deferred-controller")) toPromote.push(childrenArea)

    // Walk the visible subtree only — stop descending when we reach the children-area
    // of a closed folder (identified by its preceding <details> sibling being closed).
    // Otherwise opening the library-root folder would have querySelectorAll find
    // every deferred element in the entire tree, including those inside
    // still-collapsed folders: a "Stimulus storm".
    const walk = (node) => {
      for (const child of node.children) {
        if (child.hasAttribute("data-deferred-controller")) toPromote.push(child)
        // If this child is the children-area of a closed folder, don't recurse into it —
        // those controllers stay deferred until that folder is explicitly opened.
        const prev = child.previousElementSibling
        if (prev?.tagName === "DETAILS" && !prev.open) continue
        walk(child)
      }
    }
    walk(childrenArea)

    toPromote.forEach(el => this._promoteController(el))
  }

  _promoteController(el) {
    const deferred = el.getAttribute("data-deferred-controller")
    if (!deferred) return
    el.setAttribute("data-controller", deferred)
    el.removeAttribute("data-deferred-controller")
  }

  // Walk up the DOM from the matched file link, opening every enclosing folder.
  //
  // The folder <details> is NOT an ancestor of the file link — it is a sibling of
  // the children-area div, both living inside the inner wrapper:
  //
  //   inner-wrapper
  //     ├── <details>          ← sibling, not ancestor
  //     └── children-area div  ← ancestor of file links
  //           └── ...file nodes
  //
  // So we check each node's parent for a direct <details> child — the same lookup
  // used by FileBrowserController#toggle. When node is the children-area, its parent
  // is the inner-wrapper, and inner-wrapper > details is the folder to open.
  _openAncestorFolders(el) {
    let node = el.parentElement
    while (node && node !== this.element) {
      const details = node.parentElement?.querySelector(":scope > details")
      if (details) this._setOpen(details, true)
      node = node.parentElement
    }
  }
}
