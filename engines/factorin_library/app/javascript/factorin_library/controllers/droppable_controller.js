import { Controller } from "@hotwired/stimulus"
import { request } from "factorin_library/fetch_request"
import Sortable from "sortablejs"
import { writeSetting } from "factorin_library/storage"

// Drag-and-drop moves on the file browser: dropping an item on a folder's
// zone moves it into that folder.
//
// Every zone shares one SortableJS group ('content-items'); the receiving
// instance is the one whose this.element matches event.to. A drop is:
//   - URL: the dragged item's data-{kind}-path attribute
//   - Body: this.payloadValue (the destination, JSON-encoded by Stimulus)
//   - Accept filter: the dragged item's data-content-item-type must be in acceptValue
//
// WHERE A ROW LANDS IS WHAT IS GREEN.
//
// The green outline follows the pointer: the innermost lit zone under it.
// SortableJS keeps its own idea of which list the row is in, and the two part
// ways — it can hold the row in a folder the pointer has left, so a row taken
// out of its folder and brought back could land in the folder around it. So
// the list a drop lands in is read off the outline when the drag ends, not
// off SortableJS: the row's own folder puts it back where it was, and so does
// letting go where nothing is green.
//
// Values:
//   kind     [String] — "directory", which names the dragged item's URL
//              attribute (data-directory-path)
//   accept   [String] — the item types accepted, space-separated
//              (e.g. "note prompt attachment skill folder")
//   payload  [Object] — request body sent on drop ({folder_id: …})
// What wears the outline for a drop zone. A folder's zone is nested in a
// wrapper holding that folder and its children, so the wrapper IS the folder
// and lighting it says "into here".
//
// The library root is no exception. Its zone covers the whole tree, so the
// outline matches where a drop lands: over a folder, the innermost folder;
// anywhere else in the tree, the root, drawn around all of it.
function highlightFor(zone) {
  return zone?.parentElement || null
}

// Set on <body> for the duration of a drag. A folder row's caret and name sit
// above the row-wide drop overlay so they stay clickable at rest; while a drag
// is in flight they have to get out of its way. See drop_target.css.
const DRAGGING_CLASS = "dragging-content"

// A PICTURE OF THE ROW, NOT A SECOND COPY OF IT.
//
// The stationary clone that stands in for the row while it is being dragged is
// deep, so a folder's clone arrives carrying everything the folder's markup
// carries: the ids its drop zones are addressed by, the Stimulus controllers
// that make those zones zones, and the drop-zone data attributes themselves.
// Stimulus connects what it finds, so the clone would become a live second
// copy of the subtree — a duplicate set of drop targets, sitting under the
// pointer, that a drag could land on.
//
// Everything a live node needs is stripped, and `inert` plus pointer-events
// keeps what is left out of hit testing, so the clone is only something to
// look at.
function pictureOf(row) {
  const picture = row.cloneNode(true)
  picture.setAttribute("data-ghost", "true")
  picture.inert = true
  picture.style.pointerEvents = "none"

  const nodes = [picture, ...picture.querySelectorAll("*")]
  for (const node of nodes) {
    node.removeAttribute("id")
    node.removeAttribute("data-controller")
    node.removeAttribute("data-deferred-controller")
    node.removeAttribute("data-action")
    for (const name of Object.keys(node.dataset)) {
      if (name.startsWith("droppable")) delete node.dataset[name]
    }
  }
  return picture
}

// Every drop zone this drag may land on: one that takes the dragged type and
// is not inside the row itself. The list the row came from is one: it is
// where the row is left when the person changes their mind, and a drop there
// moves nothing (onAdd never fires for the list a row started in).
//
// That last one is the folder you are holding. Its own children area is a drop
// zone like any other, so it would light up blue the moment it left the
// ground and turn green as the pointer crossed it — a folder offering itself
// as somewhere to put itself, along with every folder inside it. The server
// refuses that move (Folder#parent_is_not_self_or_descendant), so the tree
// would be advertising a refusal.
function zonesFor(item, type) {
  return [...document.querySelectorAll('[data-controller~="droppable"]')].filter(zone => {
    if (item.contains(zone)) return false
    return (zone.dataset.droppableAcceptValue || "").split(" ").includes(type)
  })
}

export default class extends Controller {
  static values = {
    kind: String,
    accept: String,
    payload: Object
  }

  accepts(type) {
    return this.acceptValue.split(" ").includes(type)
  }

  connect() {
    this.sortable = Sortable.create(this.element, {
      group: {
        name: "content-items",
        pull: true,
        put: (to, from, dragEl) => {
          if (!this.accepts(dragEl.dataset.contentItemType)) return false
          // A folder cannot hold itself. Said here as well as in the highlight,
          // because a zone that is never lit can still be landed on.
          if (dragEl.contains(this.element)) return false
          return Boolean(dragEl.dataset[this._pathDatasetKey])
        }
      },
      animation: 0,
      sort: false,
      swapThreshold: 1,

      handle: ".drag-handle",
      // A row is lifted by the list that holds it and by no other. Lists
      // nest, and an outer one would otherwise lift the folder a pressed row
      // sits in, or a row in a folder that is no drop zone for this viewer:
      // only a folder they may write in is one, and a file's own row says
      // nothing about who is looking (NodeComponent#file_refusals). A refused
      // press is still an ordinary click.
      filter: (event) => {
        const row = event.target.closest?.(".drag-handle")?.closest("[data-draggable]")
        return Boolean(row) && row.parentElement !== this.element
      },
      preventOnFilter: false,
      ghostClass: "hidden",      // hide SortableJS placeholder; we render our own ghost
      chosenClass: "opacity-50", // dim the original item while dragging
      dragClass: "sortable-drag",

      onChoose: (evt) => {
        this.currentDragType = evt.item.dataset.contentItemType
      },

      onStart: (evt) => {
        document.body.classList.add(DRAGGING_CLASS)

        // The outline follows the pointer (#hoverAt), from every move a drag
        // makes, wherever it is.
        this.boundCheckHover = (e) => this.hoverAt(e.clientX, e.clientY)
        this.dropHighlight = null
        // Captured, because SortableJS stops dragover inside its own lists,
        // and a pointer coming back to the row's own folder moves no row, so
        // onMove alone would leave the outline green where it last moved one.
        // pointermove is the same for SortableJS's fallback, which drags
        // without dragover.
        document.addEventListener("dragover", this.boundCheckHover, true)
        document.addEventListener("pointermove", this.boundCheckHover, true)

        // A SECOND WAY TO HEAR THAT THE DRAG IS OVER.
        //
        // The outlines come off in onEnd, which SortableJS dispatches on the
        // Sortable the row was lifted from — so anything that stops that one
        // dispatch leaves the whole tree outlined, with the drag long finished
        // and no way to clear it short of a reload. The document hears the end
        // of a drag whatever happened to the row: `dragend` for a native drag,
        // `pointerup` for the fallback. #endDrag runs twice and means it once.
        this.boundEndDrag = () => this.endDrag()
        document.addEventListener("dragend", this.boundEndDrag)
        document.addEventListener("pointerup", this.boundEndDrag)

        // Stationary clone so the source row visually stays put during the drag.
        const ghost = pictureOf(evt.item)
        ghost.classList.remove("hidden")
        const nextSibling = evt.item.nextElementSibling
        if (nextSibling) {
          evt.from.insertBefore(ghost, nextSibling)
        } else {
          evt.from.appendChild(ghost)
        }

        // Light up every droppable this drag could land on.
        for (const zone of zonesFor(evt.item, this.currentDragType)) {
          highlightFor(zone)?.classList.add("drop-target-active")
        }
      },

      onEnd: (evt) => {
        this.land(evt)
        this.endDrag()
      },

      // Hover state inside the children-area container (where document dragover
      // is suppressed by SortableJS), from the pointer as everywhere else.
      // Always returns -1 to suppress the insertion cursor; we never reorder,
      // only transfer.
      onMove: (evt, originalEvent) => {
        const e = originalEvent || evt.originalEvent
        if (e?.clientX !== undefined) this.hoverAt(e.clientX, e.clientY)
        return -1
      },

      // Drops within the same list shouldn't reorder.
      onUpdate: (event) => {
        event.item.remove()
      }
    })
  }

  // The drag is over: the row goes to the zone the green outline was on
  // (see the top of this file), handled by that zone's own controller, or
  // back where it came from.
  land(event) {
    if (!event.item) return
    const highlight = this.dropHighlight
    this.dropHighlight = null
    const zone = highlight?.querySelector(':scope > [data-controller~="droppable"]')
    const target = zone && zone !== event.from
      ? this.application.getControllerForElementAndIdentifier(zone, "droppable")
      : null
    if (!target || !target.accepts(event.item.dataset.contentItemType)) {
      if (event.item.parentElement !== event.from) this.restoreDragged(event)
      return
    }
    if (event.item.parentElement !== zone) zone.appendChild(event.item)
    target.handleDrop(event)
  }

  // A drop is a request that can be refused — a move into a git mirror is,
  // and so is one the server rejects for any other reason. So the row is put
  // back unless the server confirms, and the refusal is rendered rather than
  // logged to a console nobody has open.
  //
  // SortableJS has already moved the element into the target list by the time
  // this runs, so "leave it alone" is not an option: either it is removed and
  // the re-rendered tree replaces it, or it is put back where it came from.
  // Removing it up front would make a refused move take the row out of the
  // tree entirely while nothing about the library changed.
  async handleDrop(event) {
    const path = event.item.dataset[this._pathDatasetKey]

    if (!path) {
      console.error(`[droppable] No data-${this.kindValue}-path on dragged item`)
      this.restoreDragged(event)
      return
    }

    try {
      const response = await request(path, { method: "PATCH", json: this.payloadValue || {} })
      const contentType = response.headers.get("content-type") || ""
      const isStream = contentType.includes("turbo-stream")

      if (response.ok && isStream) {
        this.followMove(response)
        Turbo.renderStreamMessage(await response.text())
        this.showLanded()
        return
      }

      this.restoreDragged(event)
      if (isStream) {
        // The refusal renders its own toast (respond_with_service_error).
        Turbo.renderStreamMessage(await response.text())
      } else {
        console.error(`[droppable] ${this.kindValue} failed:`, response.status, await response.text())
      }
    } catch (error) {
      this.restoreDragged(event)
      console.error(`[droppable] error during ${this.kindValue} drop:`, error)
    } finally {
      this.clearHover()
    }
  }

  // THE ROW STAYS IN SIGHT WHERE IT LANDED.
  //
  // Leaving the row to the live-update broadcast, which redraws the tree for
  // everyone watching the library, would lose it whenever that broadcast is
  // late or never comes. And when it does come, the folder the row went into
  // is usually a collapsed one, so the redrawn tree hides it anyway.
  //
  // So the row is left where SortableJS put it, the folder it went into is
  // opened, and remembered as open the same way a click on its caret is
  // (sidebar_nav keys it by data-folder-key), and the tree this drop happened
  // in is redrawn from the server now rather than whenever the broadcast lands.
  showLanded() {
    const folder = this.element.closest(".file-browser-folder[data-folder-key]")
    const details = folder?.querySelector(":scope > div > details")
    if (details) details.open = true
    const key = folder?.dataset.folderKey
    if (key) writeSetting(`sidebar:folder:${key}`, "open")

    this.element.closest("turbo-frame")?.reload?.()
  }

  // The address bar, after the thing it names has moved. Only when the page you
  // are on IS the moved row: the page is still the right page, the same item
  // with the same content, so the location is rewritten rather than visited.
  //
  // Leaving it alone costs more than a stale URL. The sidebar marks "you are
  // here" by matching the location against the tree's own links
  // (sidebar_nav#_updateActive), and opening the ancestor folders is what that
  // match does — so a URL naming a path that no longer exists comes back from
  // the tree refresh with no selection and every folder shut.
  //
  // The match is a prefix because a folder move carries its descendants:
  // standing on a file inside the folder that moved is the same situation one
  // level down, and the tail of the path is unchanged.
  followMove(response) {
    const from = response.headers.get("X-Moved-From")
    const to = response.headers.get("X-Moved-To")
    if (!from || !to) return

    const here = window.location.pathname
    if (here !== from && !here.startsWith(`${from}/`)) return

    // Everything after the path comes along. The fragment is not decoration
    // here: content_tabs_controller keeps the open tab in it, so rewriting the
    // address without it would move the item and close the tab you were
    // reading.
    history.replaceState(
      history.state, "",
      to + here.slice(from.length) + window.location.search + window.location.hash
    )
  }

  // Back to the list and position it was dragged out of.
  restoreDragged(event) {
    const from = event.from
    if (!from || !event.item) return

    const before = from.children[event.oldIndex] || null
    from.insertBefore(event.item, before)
  }

  // The one zone the pointer is over, or none. Cleared on its own query rather
  // than against the active set: onMove marks whatever it is over, which is not
  // always a zone that accepted this drag, and a hover on an element nothing
  // clears is the row that stays lit through every later drag.
  // The innermost lit zone under the pointer is the one that turns green.
  // Folder zones nest, so testing each zone's rectangle would light a whole
  // column of ancestors; the element under the pointer answers once.
  hoverAt(x, y) {
    const under = document.elementFromPoint(x, y)
    this.dropHighlight = under?.closest(".drop-target-active") || null
    this.hover(this.dropHighlight)
  }

  hover(zone) {
    for (const el of document.querySelectorAll(".drop-target-hover")) {
      if (el !== zone) el.classList.remove("drop-target-hover")
    }
    zone?.classList.add("drop-target-hover")
  }

  clearHover() {
    this.hover(null)
  }

  // Put the page back the way a drag found it. Idempotent, because it is
  // reached from onEnd and from the document's own end-of-drag events, and
  // whichever arrives first is the one that does the work.
  endDrag() {
    if (this.boundCheckHover) {
      document.removeEventListener("dragover", this.boundCheckHover, true)
      document.removeEventListener("pointermove", this.boundCheckHover, true)
      this.boundCheckHover = null
    }
    if (this.boundEndDrag) {
      document.removeEventListener("dragend", this.boundEndDrag)
      document.removeEventListener("pointerup", this.boundEndDrag)
      this.boundEndDrag = null
    }

    document.body.classList.remove(DRAGGING_CLASS)
    document.querySelectorAll("[data-ghost='true']").forEach(g => g.remove())
    document.querySelectorAll(".drop-target-active").forEach(el => {
      el.classList.remove("drop-target-active")
    })
    this.clearHover()
    this.currentDragType = null
  }

  // The dataset key of the dragged item's URL attribute:
  // "directory" → "directoryPath" (data-directory-path).
  get _pathDatasetKey() {
    return `${this.kindValue}Path`
  }

  disconnect() {
    // The tree is re-rendered on every successful move, so an instance can be
    // torn down mid-drag; its listeners are on the document and would outlive it.
    if (this.boundCheckHover || this.boundEndDrag) this.endDrag()

    if (this.sortable) {
      this.sortable.destroy()
      this.sortable = null
    }
  }
}
