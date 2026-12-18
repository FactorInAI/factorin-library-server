/**
 * Lezer markdown inline extension for Obsidian-style wikilinks.
 *
 * Recognizes [[target]] and [[target|alias]] as WikiLink nodes.
 * Wikilinks are single-line only; newlines inside [[ ]] abort parsing.
 *
 * Node tree:
 *   WikiLink
 *     WikiLinkMark    "[[" opener           (no tag — styled entirely by the ViewPlugin)
 *     WikiLinkTarget  VFS path              (no tag — styled entirely by the ViewPlugin)
 *     WikiLinkMark    "|" separator         (no tag — styled entirely by the ViewPlugin)
 *     WikiLinkAlias   display name          (no tag — styled entirely by the ViewPlugin)
 *     WikiLinkMark    "]]" closer           (no tag — styled entirely by the ViewPlugin)
 *
 * Sub-tokens carry no Lezer tags deliberately: assigning tags.processingInstruction to
 * WikiLinkMark caused oneDark's unlayered ͼ-scoped rule to paint the brackets green in
 * dark mode, overriding our cm-prose-* CSS. All WikiLink styling is owned by the
 * plugin in live_preview/wikilinks.js.
 *
 * @returns {import("@codemirror/lang-markdown").MarkdownExtension}
 */
export function makeWikilinkExtension(_tags) {
  const CH_OPEN  = 91   // [
  const CH_CLOSE = 93   // ]
  const CH_PIPE  = 124  // |
  const CH_LF    = 10
  const CH_CR    = 13
  const CH_BANG  = 33   // !

  return {
    defineNodes: [
      { name: "WikiLink" },
      { name: "WikiLinkMark" },
      { name: "WikiLinkTarget" },
      { name: "WikiLinkAlias" },
    ],

    parseInline: [{
      name: "WikiLink",
      // Run before the standard Link parser so [[ isn't consumed as a lone [
      // that then fails link parsing and leaves the second [ unmatched.
      before: "Link",
      parse(cx, next, pos) {
        return next === CH_OPEN ? parseWikiLink(cx, pos) : -1
      }
    }, {
      // ![[name]] embeds a file. Without this the Image parser takes "![" and
      // the wikilink never forms; here the "!" stays plain text in front of an
      // ordinary WikiLink node, which is how live preview recognizes an embed.
      name: "WikiEmbed",
      before: "Image",
      parse(cx, next, pos) {
        return next === CH_BANG ? parseWikiLink(cx, pos + 1) : -1
      }
    }]
  }

  // A WikiLink opening at pos, added to cx; returns its end, or -1.
  function parseWikiLink(cx, pos) {
    // Must open with [[
    if (cx.char(pos) !== CH_OPEN || cx.char(pos + 1) !== CH_OPEN) return -1

    const contentStart = pos + 2
    let pipePos = -1

    for (let i = contentStart; i < cx.end; i++) {
      const ch = cx.char(i)

      // No multi-line wikilinks
      if (ch === CH_LF || ch === CH_CR) return -1

      // Record first pipe (alias separator) — ignore subsequent pipes
      if (ch === CH_PIPE && pipePos < 0) { pipePos = i; continue }

      // Closing ]] found
      if (ch === CH_CLOSE && cx.char(i + 1) === CH_CLOSE) {
        const contentEnd = i

        // Reject [[]] (empty) and [[|alias]] (empty target)
        if (contentEnd === contentStart) return -1
        if (pipePos === contentStart) return -1

        const children = [cx.elt("WikiLinkMark", pos, pos + 2)]

        if (pipePos >= 0) {
          children.push(cx.elt("WikiLinkTarget", contentStart, pipePos))
          children.push(cx.elt("WikiLinkMark",   pipePos, pipePos + 1))
          if (pipePos + 1 < contentEnd) {
            children.push(cx.elt("WikiLinkAlias", pipePos + 1, contentEnd))
          }
        } else {
          children.push(cx.elt("WikiLinkTarget", contentStart, contentEnd))
        }

        children.push(cx.elt("WikiLinkMark", i, i + 2))
        return cx.addElement(cx.elt("WikiLink", pos, i + 2, children))
      }
    }

    return -1  // no closing ]] before end of inline context
  }
}
