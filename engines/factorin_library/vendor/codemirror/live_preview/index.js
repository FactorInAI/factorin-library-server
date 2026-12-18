// Live preview for markdown: hides syntax around the cursor, and draws bullets,
// task checkboxes, wikilinks, code blocks, blockquotes and tables.
// Every live-preview rule lives in this folder; the controller only wires it in.
//
//   reveal.js        the one rule for when a node shows its source, and the
//                    pointer freeze that keeps lines still during a click or drag
//   rich_edit.js     hidden marks, bullets, checkboxes, wikilinks, and the line
//                    styles that draw code blocks and blockquotes
//   render_block.js  tables, swapped for a rendered <table> (table_widget.js)
//   images.js        library images, and why an absolute URL is never drawn
//
// rich_edit.js, render_block.js and highlight_style.js began as
// segphault/codemirror-rich-markdoc (MIT, Ryan Paul), vendored here as plain
// modules so a fix is one change in this repo rather than a PR to a fork.
//
// A read-only editor (EditorView.editable false) never reveals anything, so it
// reads as fully rendered prose with the same code.
//
//   livePreview()
import { syntaxHighlighting } from "@codemirror/language"
import { markdown } from "@codemirror/lang-markdown"
import { Table, TaskList, Strikethrough } from "@lezer/markdown"

import highlightStyle from "./highlight_style.js"
import richEdit from "./rich_edit.js"
import renderBlock, { renderBlockClicks } from "./render_block.js"
import { pointerFreeze } from "./reveal.js"
import { imageResolver } from "./images.js"
import { makeWikilinkExtension } from "../wikilink_extension.js"

// resolveImage: (path) => URL of a library file's bytes, or null. Without it
// no image is drawn (images.js).
export function livePreview({ resolveImage } = {}) {
  return [
    imageResolver.of(resolveImage ?? null),
    pointerFreeze,
    richEdit,
    renderBlock(),
    renderBlockClicks,
    syntaxHighlighting(highlightStyle),
    // Exactly the GFM we want: not markdownLanguage, whose Autolink would turn
    // every bare URL into a URL node that live preview hides.
    // Setext headings (text underlined with --- or ===) are off: they misfire on
    // lines ending in a colon followed by list items, producing spurious headings.
    markdown({
      extensions: [Table, TaskList, Strikethrough, { remove: ["SetextHeading"] }, makeWikilinkExtension()]
    })
  ]
}
