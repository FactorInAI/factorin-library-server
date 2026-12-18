// The fork's base token styles, from segphault/codemirror-rich-markdoc (MIT).
// The controller's proseHighlight layers the app's own classes on top.
//
// Headings set only their family here. This style is injected unlayered, so
// whatever it sets beats codemirror.css; size and weight are left to the
// .cm-prose-h* rules there, which follow the app's heading scale.
import { HighlightStyle } from "@codemirror/language"
import { tags as t } from "@lezer/highlight"

export default HighlightStyle.define([
  { tag: t.heading1, fontFamily: "sans-serif", textDecoration: "none" },
  { tag: t.heading2, fontFamily: "sans-serif", textDecoration: "none" },
  { tag: t.heading3, fontFamily: "sans-serif", textDecoration: "none" },
  { tag: t.heading4, fontFamily: "sans-serif", textDecoration: "none" },
  { tag: t.link, fontFamily: "sans-serif", textDecoration: "underline", color: "blue" },
  { tag: t.emphasis, fontFamily: "sans-serif", fontStyle: "italic" },
  { tag: t.strong, fontFamily: "sans-serif", fontWeight: "bold" },
  { tag: t.strikethrough, textDecoration: "line-through" },
  { tag: t.monospace, fontFamily: "monospace" },
  { tag: t.content, fontFamily: "sans-serif" },
  { tag: t.meta, color: "darkgrey" }
])
