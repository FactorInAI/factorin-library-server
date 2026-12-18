// Swaps tables away from the caret for a rendered <table> (table_widget.js).
// Began as segphault/codemirror-rich-markdoc's block renderer (MIT).
//
// Tables reveal by the shared rule (reveal.js), and widgets are rebuilt only
// when the doc, the syntax tree or the set of revealed blocks changes — not on
// every transaction — and never while the pointer is down.
import { Decoration, EditorView } from "@codemirror/view"
import { RangeSet, StateField } from "@codemirror/state"
import { syntaxTree } from "@codemirror/language"
import { isRevealed, pointerDown, pointerReleased } from "./reveal.js"
import { TableWidget } from "./table_widget.js"

// Every table: { from, to, table } with the lezer node.
function findBlocks(state) {
  const blocks = []
  syntaxTree(state).iterate({
    enter(node) {
      if (node.name !== "Table") return
      blocks.push({ from: node.from, to: node.to, table: node.node })
      return false
    }
  })
  return blocks
}

function revealedKey(state, blocks) {
  return blocks.map(b => isRevealed(state, b.from, b.to) ? "1" : "0").join("")
}

function decorate(state, blocks) {
  const decorations = []
  for (const block of blocks) {
    if (isRevealed(state, block.from, block.to)) continue
    const widget = new TableWidget(state.doc, block.table)
    decorations.push(Decoration.replace({ widget, block: true }).range(block.from, block.to))
  }
  return RangeSet.of(decorations, true)
}

function compute(state) {
  const blocks = findBlocks(state)
  return { blocks, key: revealedKey(state, blocks), decorations: decorate(state, blocks) }
}

export default function renderBlock() {
  return StateField.define({
    create(state) {
      return compute(state)
    },

    update(value, tr) {
      if (tr.state.field(pointerDown, false))
        return tr.docChanged ? { ...value, decorations: value.decorations.map(tr.changes) } : value

      if (tr.docChanged || pointerReleased(tr) || syntaxTree(tr.startState) != syntaxTree(tr.state))
        return compute(tr.state)

      if (!tr.selection) return value
      const key = revealedKey(tr.state, value.blocks)
      return key === value.key ? value : { ...value, key, decorations: decorate(tr.state, value.blocks) }
    },

    provide(field) {
      return EditorView.decorations.from(field, value => value.decorations)
    }
  })
}

// A click on a rendered table puts the caret at the clicked cell (or the start
// of the table) and claims the event, so CodeMirror does not then move the
// caret again onto whatever source has appeared under the pointer. A Cmd or
// Ctrl click on a link leaves the table drawn, for the click that follows it.
export const renderBlockClicks = EditorView.domEventHandlers({
  mousedown(event, view) {
    const target = event.target
    if (!(target instanceof Element)) return false
    const block = target.closest(".cm-md-table")
    if (!block || !view.state.facet(EditorView.editable)) return false
    if ((event.metaKey || event.ctrlKey) && target.closest("[data-link-target]")) return true
    const cell = target.closest("[data-pos]")
    const anchor = cell ? Number(cell.dataset.pos) : view.posAtDOM(block)
    view.dispatch({ selection: { anchor } })
    view.focus()
    return true
  }
})
