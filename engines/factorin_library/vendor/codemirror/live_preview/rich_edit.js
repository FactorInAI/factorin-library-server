// Every inline live-preview rule in one pass: hides syntax marks, draws bullets
// and task checkboxes, and collapses wikilinks — unless the node is revealed
// (reveal.js), draws library images (images.js) — and marks every line of a code block or blockquote, so each
// draws as one block. Began as segphault/codemirror-rich-markdoc's RichEditPlugin (MIT).
//
// Hidden text is replaced, not styled away: CodeMirror then measures the line
// correctly, and the same ranges are published as atomicRanges so the caret
// and a selection step over them in one keystroke.
import { Decoration, EditorView, GutterMarker, ViewPlugin, WidgetType, gutterLineClass } from "@codemirror/view"
import { RangeSetBuilder, StateField } from "@codemirror/state"
import { syntaxTree } from "@codemirror/language"
import { isRevealed, pointerDown, pointerReleased, updateKind } from "./reveal.js"
import { ImageWidget, imageUrl, isImageName } from "./images.js"

// Nodes that show their own marks when revealed.
const CONTAINERS = [
  "InlineCode", "Emphasis", "StrongEmphasis", "Strikethrough", "FencedCode",
  "Link", "Image", "Autolink", "LinkReference"
]

const HIDDEN = [
  "HardBreak", "LinkMark", "EmphasisMark", "StrikethroughMark", "CodeMark", "CodeInfo", "URL"
]

const hide = Decoration.replace({})
const link = Decoration.mark({ class: "cm-prose-link" })
// A code block is a surface, so every line of it is decorated, blank ones
// included; the first and last carry its padding and corners. While a fenced
// block is not revealed its fence lines are empty, and cm-md-codefence
// collapses them so they add no height of their own.
// Quote marks may precede it when the block sits inside a blockquote.
const CLOSING_FENCE = /^[\s>]*(`{3,}|~{3,})\s*$/

// The line numbers of a fenced block's fence lines while they are collapsed:
// none while the block is revealed, and no closing one for a fence left open,
// which runs to the end of the doc with code on its last line.
function collapsedFences(state, node) {
  if (node.name !== "FencedCode" || isRevealed(state, node.from, node.to)) return []
  const first = state.doc.lineAt(node.from).number, last = state.doc.lineAt(node.to).number
  return last > first && CLOSING_FENCE.test(state.doc.line(last).text) ? [first, last] : [first]
}
const codeLines = new Map()
function codeLine(first, last, fence) {
  const cls = "cm-md-codeblock" + (first ? " cm-md-codeblock-first" : "") +
    (last ? " cm-md-codeblock-last" : "") + (fence ? " cm-md-codefence" : "")
  if (!codeLines.has(cls)) codeLines.set(cls, Decoration.line({ class: cls }))
  return codeLines.get(cls)
}

// An image's alt text as plain text, the way an HTML renderer gives it: the
// text of [from, to) without emphasis, code or link marks, link URLs and
// titles, or the backslash of an escape.
const ALT_MARKS = ["EmphasisMark", "CodeMark", "StrikethroughMark", "LinkMark", "URL", "LinkTitle", "LinkLabel"]
function plainText(state, from, to) {
  let text = "", pos = from
  syntaxTree(state).iterate({
    from, to,
    enter(node) {
      if (node.to <= from || node.from >= to) return false
      if (node.from < from || node.to > to) return
      if (node.name === "Escape") {
        text += state.doc.sliceString(pos, node.from)
        pos = node.from + 1
        return false
      }
      if (ALT_MARKS.includes(node.name)) {
        text += state.doc.sliceString(pos, node.from)
        pos = node.to
        return false
      }
    }
  })
  return text + state.doc.sliceString(pos, to)
}

// A horizontal rule's line, its "---" hidden, drawn as a rule by codemirror.css.
const ruleLine = Decoration.line({ class: "cm-md-hr" })

// A blockquote's lines carry its depth, which codemirror.css turns into one
// rule per level. Its "> " marks hide until the caret is in the quote.
const quoteLines = new Map()
function quoteLine(depth) {
  if (!quoteLines.has(depth))
    quoteLines.set(depth, Decoration.line({ class: "cm-md-blockquote", attributes: { style: `--quote-depth: ${depth}` } }))
  return quoteLines.get(depth)
}

function quoteDepth(node) {
  let depth = 0
  for (let n = node; n; n = n.parent) if (n.name === "Blockquote") depth++
  return depth
}

function outermostQuote(node) {
  let outer = null
  for (let n = node; n; n = n.parent) if (n.name === "Blockquote") outer = n
  return outer
}

// Below a list item's first line, a paragraph, code block or blockquote in it
// is indented in the source to the item's content column. Those leading spaces
// are hidden and the line is indented by list depth instead, so wrapped text,
// a code block's ground and a quote's rule all start under the item's text.
const listLines = new Map()
function listLine(depth) {
  if (!listLines.has(depth))
    listLines.set(depth, Decoration.line({ class: "cm-md-listblock", attributes: { style: `--list-depth: ${depth}` } }))
  return listLines.get(depth)
}

// { column, depth, markerLine } for the innermost list item around node, or null.
function listIndent(doc, node) {
  let item = null, depth = 0
  for (let n = node.parent; n; n = n.parent) if (n.name === "ListItem") { item ??= n; depth++ }
  const mark = item?.getChild("ListMark")
  if (!mark) return null
  const line = doc.lineAt(mark.from)
  let column = mark.to - line.from
  const max = column + 4
  while (column < max && line.text[column] === " ") column++
  return { column, depth, markerLine: line.number }
}

class BulletWidget extends WidgetType {
  toDOM() {
    const s = document.createElement("span")
    s.className = "cm-bullet-sym"
    s.textContent = "•"
    return s
  }
  // All instances render identically so CM can reuse them without re-measuring.
  eq() { return true }
}

class CheckboxWidget extends WidgetType {
  constructor(checked, readonly) { super(); this.checked = checked; this.readonly = readonly }
  eq(other) { return other.checked === this.checked && other.readonly === this.readonly }
  toDOM() {
    const input = document.createElement("input")
    input.type = "checkbox"
    input.className = "cm-task-checkbox"
    input.checked = this.checked
    input.disabled = this.readonly
    return input
  }
  ignoreEvent() { return false }
}

function build(view) {
  const { state } = view
  const readonly = !state.facet(EditorView.editable)
  const doc = state.doc
  const decos = []
  const quoteDepths = new Map()
  const listIndents = new Map()   // line number -> { column, depth }

  const indentInList = (node) => {
    const indent = listIndent(doc, node.node)
    if (!indent) return
    const first = doc.lineAt(node.from).number, last = doc.lineAt(node.to).number
    for (let n = first; n <= last; n++)
      if (n !== indent.markerLine && !listIndents.has(n)) listIndents.set(n, indent)
  }
  const add = (deco, from, to) => {
    if (to <= from && !deco.spec.widget) return
    // A plugin may not replace a line break (a HardBreak ends in one), so a
    // replacement stops at each line end and the newline itself stays.
    if (deco === hide) {
      for (let line = doc.lineAt(from); ; line = doc.line(line.number + 1)) {
        const end = Math.min(to, line.to)
        const start = Math.max(from, line.from)
        if (end > start) decos.push(deco.range(start, end))
        if (to <= line.to + 1 || line.number === doc.lines) break
      }
      return
    }
    decos.push(deco.range(from, to))
  }

  for (const { from, to } of view.visibleRanges) {
    syntaxTree(state).iterate({
      from, to,
      enter(node) {
        const { name } = node

        if (name === "Paragraph") indentInList(node)

        if (name === "HorizontalRule") {
          if (!isRevealed(state, node.from, node.to)) {
            add(hide, node.from, node.to)
            decos.push(ruleLine.range(doc.lineAt(node.from).from))
          }
          return false
        }

        if (name === "Blockquote") {
          const depth = quoteDepth(node.node)
          const first = doc.lineAt(node.from).number, last = doc.lineAt(node.to).number
          for (let n = first; n <= last; n++) quoteDepths.set(n, Math.max(quoteDepths.get(n) ?? 0, depth))
          indentInList(node)
        }

        if (name === "QuoteMark") {
          const quote = outermostQuote(node.node)
          if (quote && !isRevealed(state, quote.from, quote.to)) {
            const end = doc.sliceString(node.to, node.to + 1) === " " ? node.to + 1 : node.to
            add(hide, node.from, end)
          }
          return
        }

        if (name === "FencedCode" || name === "CodeBlock") {
          indentInList(node)
          const first = doc.lineAt(node.from).number, last = doc.lineAt(node.to).number
          const fences = collapsedFences(state, node)
          for (let n = first; n <= last; n++)
            decos.push(codeLine(n === first, n === last, fences.includes(n)).range(doc.line(n).from))
        }

        if ((name.startsWith("ATXHeading") || CONTAINERS.includes(name)) &&
            isRevealed(state, node.from, node.to))
          return false

        // ![alt](path): a library image draws as itself. Anything images.js
        // will not draw (an absolute URL above all) falls through and reads as
        // its alt text, like a link.
        if (name === "Image") {
          const [open, close] = node.node.getChildren("LinkMark")
          const target = node.node.getChild("URL")
          const url = target && close &&
            imageUrl(state, doc.sliceString(target.from, target.to).replace(/^<|>$/g, ""))
          if (url) {
            const widget = new ImageWidget(url, plainText(state, open.to, close.from))
            add(Decoration.replace({ widget }), node.from, node.to)
            return false
          }
        }

        if (name === "WikiLink") {
          // ![[name.png]] embeds an image: the "!" is outside the node.
          const embed = node.from > 0 && doc.sliceString(node.from - 1, node.from) === "!"
          if (embed && !isRevealed(state, node.from - 1, node.to)) {
            const target = node.node.getChild("WikiLinkTarget")
            const file = target && doc.sliceString(target.from, target.to)
            const url = file && isImageName(file) && imageUrl(state, file)
            if (url) {
              const alias = node.node.getChild("WikiLinkAlias")
              const alt = alias ? doc.sliceString(alias.from, alias.to) : file
              add(Decoration.replace({ widget: new ImageWidget(url, alt) }), node.from - 1, node.to)
              return false
            }
          }
          if (isRevealed(state, node.from, node.to)) {
            add(link, node.from, node.to)
          } else {
            const display = node.node.getChild("WikiLinkAlias") ?? node.node.getChild("WikiLinkTarget")
            if (display) {
              add(hide, node.from, display.from)
              add(link, display.from, display.to)
              add(hide, display.to, node.to)
            }
          }
          return false
        }

        if (name === "ListMark" && node.matchContext(["BulletList", "ListItem"])) {
          const marker = node.node.parent.getChild("Task")?.getChild("TaskMarker")
          if (marker) {
            // "- [ ]" / "- [x]" becomes a checkbox; the space after it stays.
            if (!isRevealed(state, node.from, marker.to)) {
              const checked = doc.sliceString(marker.from + 1, marker.to - 1).toLowerCase() === "x"
              add(Decoration.replace({ widget: new CheckboxWidget(checked, readonly) }), node.from, marker.to)
            }
          } else if (!isRevealed(state, node.from, node.to)) {
            add(Decoration.replace({ widget: new BulletWidget() }), node.from, node.to)
          }
          return
        }

        if (name === "HeaderMark") {
          // Absorb the space after "##" so a heading has no leading gap.
          const end = doc.sliceString(node.to, node.to + 1) === " " ? node.to + 1 : node.to
          add(hide, node.from, end)
        }

        if (HIDDEN.includes(name)) add(hide, node.from, node.to)
      }
    })
  }

  for (const [n, depth] of quoteDepths) decos.push(quoteLine(depth).range(doc.line(n).from))
  for (const [n, { column, depth }] of listIndents) {
    const line = doc.line(n)
    let spaces = 0
    while (spaces < column && line.text[spaces] === " ") spaces++
    if (spaces) decos.push(hide.range(line.from, line.from + spaces))
    decos.push(listLine(depth).range(line.from))
  }

  return Decoration.set(decos, true)
}

function atomic(decorations) {
  const builder = new RangeSetBuilder()
  for (let iter = decorations.iter(); iter.value; iter.next())
    if (iter.value.spec.widget !== undefined || !iter.value.spec.class) builder.add(iter.from, iter.to, iter.value)
  return builder.finish()
}

const richEdit = ViewPlugin.fromClass(class {
  constructor(view) {
    this.decorations = build(view)
    this.atomic = atomic(this.decorations)
  }

  update(u) {
    const kind = updateKind(u)
    if (kind === "map") this.decorations = this.decorations.map(u.changes)
    else if (kind === "rebuild") this.decorations = build(u.view)
    else return
    this.atomic = atomic(this.decorations)
  }
}, { decorations: v => v.decorations })

// Toggle the source when an enabled checkbox is clicked. Handle "click" and
// preventDefault so the input's own toggle is canceled: the checked state comes
// only from the source edit, which rebuilds the widget.
const toggleOnClick = EditorView.domEventHandlers({
  click(event, view) {
    const target = event.target
    if (!(target instanceof HTMLInputElement) || !target.classList.contains("cm-task-checkbox") || target.disabled)
      return false
    const pos = view.posAtDOM(target)
    const marker = syntaxTree(view.state).resolveInner(pos, 1).parent?.getChild("Task")?.getChild("TaskMarker")
    if (!marker) return false
    const charPos = marker.from + 1
    const insert = view.state.doc.sliceString(charPos, charPos + 1).toLowerCase() === "x" ? " " : "x"
    view.dispatch({ changes: { from: charPos, to: charPos + 1, insert } })
    event.preventDefault()
    return true
  }
})

// A collapsed fence line has no height, so its gutter entries (line number,
// fold marker) would sit on top of the next line's; this hides them. Gutters
// read state, not a view plugin, so the same rule runs here over the whole
// doc, frozen like everything else while the pointer is down.
class FenceGutterMarker extends GutterMarker {
  elementClass = "cm-md-codefence-gutter"
}
const fenceGutterMarker = new FenceGutterMarker()

function fenceGutterLines(state) {
  const builder = new RangeSetBuilder()
  syntaxTree(state).iterate({
    enter(node) {
      if (node.name === "Paragraph" || node.name.startsWith("ATXHeading")) return false
      if (node.name !== "FencedCode") return
      for (const n of collapsedFences(state, node)) builder.add(state.doc.line(n).from, state.doc.line(n).from, fenceGutterMarker)
      return false
    }
  })
  return builder.finish()
}

const fenceGutter = StateField.define({
  create: fenceGutterLines,
  update(lines, tr) {
    if (tr.state.field(pointerDown, false)) return tr.docChanged ? lines.map(tr.changes) : lines
    if (tr.docChanged || tr.selection || pointerReleased(tr) || syntaxTree(tr.startState) != syntaxTree(tr.state))
      return fenceGutterLines(tr.state)
    return lines
  },
  provide: field => gutterLineClass.from(field)
})

export default [
  richEdit,
  fenceGutter,
  EditorView.atomicRanges.of(view => view.plugin(richEdit)?.atomic ?? Decoration.none),
  toggleOnClick
]
