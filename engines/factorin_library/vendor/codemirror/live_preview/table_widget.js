// Draws a GFM table as a real <table>, read straight from the lezer tree:
// TableHeader and TableRow give the rows, TableCell the cells, and the
// TableDelimiter row ("| :-- | --: |") the alignment. Cell text goes through the
// same inline rules as prose, and the table itself takes the document's body
// type (cm-prose-body). Each cell carries its source position, so a click
// reveals the table with the caret in that cell.
import { WidgetType } from "@codemirror/view"

function alignments(doc, table) {
  const delimiter = table.getChildren("TableDelimiter").find(d => d.parent === table)
  if (!delimiter) return []
  return doc.sliceString(delimiter.from, delimiter.to)
    .replace(/^\s*\|/, "").replace(/\|\s*$/, "")
    .split("|")
    .map(spec => {
      spec = spec.trim()
      if (spec.startsWith(":") && spec.endsWith(":")) return "center"
      if (spec.endsWith(":")) return "right"
      if (spec.startsWith(":")) return "left"
      return null
    })
}

const MARKS = ["EmphasisMark", "StrikethroughMark", "CodeMark", "LinkMark", "URL", "LinkTitle", "LinkLabel"]
// Code and links are spans with the classes the rest of the document wears, so
// a cell styles exactly like a line: no table-only rules to drift. A link is
// not an <a>, since the editor decides where it goes: it carries its target as
// written (data-link-target), which the editor's click handler follows.
const ELEMENTS = {
  Emphasis: ["em"], StrongEmphasis: ["strong"], Strikethrough: ["s"],
  InlineCode: ["span", "cm-prose-code"], Link: ["span", "cm-prose-link"], WikiLink: ["span", "cm-prose-link"]
}

// Appends the text of [from, to) to parent, rendering inline children of node.
function renderInline(doc, node, from, to, parent) {
  let pos = from
  for (let child = node.firstChild; child; child = child.nextSibling) {
    if (child.from > pos) parent.append(doc.sliceString(pos, child.from))
    pos = child.to
    if (MARKS.includes(child.name)) continue
    const element = ELEMENTS[child.name]
    if (!element) { parent.append(doc.sliceString(child.from, child.to)); continue }
    const [tagName, className] = element
    const el = document.createElement(tagName)
    if (className) el.className = className
    const target = child.getChild(child.name === "WikiLink" ? "WikiLinkTarget" : "URL")
    if (target) el.dataset.linkTarget = doc.sliceString(target.from, target.to)
    if (child.name === "WikiLink") {
      const display = child.getChild("WikiLinkAlias") ?? child.getChild("WikiLinkTarget")
      el.textContent = display ? doc.sliceString(display.from, display.to) : doc.sliceString(child.from, child.to)
    } else {
      renderInline(doc, child, child.from, child.to, el)
    }
    parent.append(el)
  }
  if (to > pos) parent.append(doc.sliceString(pos, to))
}

export class TableWidget extends WidgetType {
  constructor(doc, table) {
    super()
    this.source = doc.sliceString(table.from, table.to)
    this.from = table.from
    this.rows = []
    const align = alignments(doc, table)
    for (let row = table.firstChild; row; row = row.nextSibling) {
      if (row.name !== "TableHeader" && row.name !== "TableRow") continue
      const cells = row.getChildren("TableCell").map((cell, i) => ({ cell, align: align[i] }))
      this.rows.push({ header: row.name === "TableHeader", cells, pos: row.from })
    }
    this.doc = doc
  }

  // Compare source and position: a changed table re-renders, a moved one keeps
  // its DOM but must not keep stale cell positions.
  eq(other) { return other.source === this.source && other.from === this.from }

  toDOM() {
    const wrapper = document.createElement("div")
    wrapper.className = "cm-md-table"
    wrapper.setAttribute("contenteditable", "false")
    const table = document.createElement("table")
    table.className = "cm-prose-body"
    const head = document.createElement("thead")
    const body = document.createElement("tbody")
    for (const { header, cells, pos } of this.rows) {
      const tr = document.createElement("tr")
      for (const { cell, align } of cells) {
        const td = document.createElement(header ? "th" : "td")
        if (align) td.style.textAlign = align
        td.dataset.pos = cell.from
        renderInline(this.doc, cell, cell.from, cell.to, td)
        tr.append(td)
      }
      if (!cells.length) tr.dataset.pos = pos
      ;(header ? head : body).append(tr)
    }
    table.append(head, body)
    wrapper.append(table)
    return wrapper
  }

  // While editing, CM takes the table's events so a click lands the cursor in
  // its source. Read-only, it hands them to the browser: CM would otherwise
  // turn a drag into a selection of the whole widget, and a cell or row could
  // not be selected without the lines around it. A click on a link is the
  // editor's either way, which follows it.
  ignoreEvent(event) {
    if (event.type === "click" && event.target.closest?.("[data-link-target]")) return false
    return !event.target.closest?.(".cm-content[contenteditable='true']")
  }
}
