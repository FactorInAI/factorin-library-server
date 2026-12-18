// The one reveal rule every live-preview plugin asks, and the pointer freeze.
//
// A node shows its source when the editor is editable and any selection range
// touches it, ends included — so the caret never sits inside hidden text. In a
// read-only editor nothing is ever revealed.
//
// While a pointer is down, decorations are mapped through changes rather than
// rebuilt, so drag-selecting across a link does not reflow the line under the
// mouse, and a click lands where it was aimed before the source appears. The
// rebuild happens on pointerup.
import { EditorView, ViewPlugin } from "@codemirror/view"
import { StateEffect, StateField } from "@codemirror/state"
import { syntaxTree } from "@codemirror/language"

export function isRevealed(state, from, to) {
  if (!state.facet(EditorView.editable)) return false
  return state.selection.ranges.some(r => r.from <= to && r.to >= from)
}

const setPointerDown = StateEffect.define()

export const pointerDown = StateField.define({
  create: () => false,
  update(down, tr) {
    for (const e of tr.effects) if (e.is(setPointerDown)) down = e.value
    return down
  }
})

export function pointerReleased(tr) {
  return tr.effects.some(e => e.is(setPointerDown) && !e.value)
}

const pointerTracker = ViewPlugin.fromClass(class {
  constructor(view) {
    this.view = view
    this.release = () => {
      document.removeEventListener("pointerup", this.release)
      document.removeEventListener("pointercancel", this.release)
      if (this.view.state.field(pointerDown, false))
        this.view.dispatch({ effects: setPointerDown.of(false) })
    }
  }
  destroy() { this.release() }
}, {
  eventHandlers: {
    pointerdown(event, view) {
      if (event.button !== 0) return false
      view.dispatch({ effects: setPointerDown.of(true) })
      document.addEventListener("pointerup", this.release)
      document.addEventListener("pointercancel", this.release)
      return false
    }
  }
})

export const pointerFreeze = [pointerDown, pointerTracker]

// For a ViewPlugin: "map" while the pointer is down, "rebuild" when something
// the decorations depend on changed, otherwise null.
export function updateKind(u) {
  const frozen = u.state.field(pointerDown, false)
  const released = u.transactions.some(pointerReleased)
  if (frozen) return u.docChanged ? "map" : null
  if (released || u.docChanged || u.viewportChanged || u.selectionSet || u.focusChanged ||
      syntaxTree(u.startState) != syntaxTree(u.state))
    return "rebuild"
  return null
}
