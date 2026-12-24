import { Controller } from "@hotwired/stimulus"
import { navigateFrameElement } from "factorin_library/turbo_streams"

// CodeMirror 6 editor controller with markdown default and optional language support.
// When no language is set (or language is "markdown"), renders a full markdown editor.
// Pass data-codemirror-editor-language-value to enable language-specific syntax highlighting.
//
// Styling layers — see engines/factorin_library/app/assets/tailwind/factorin_library/components/codemirror.css for the decision matrix.
// Structural .cm-* class styles → CSS file. Token (HighlightStyle) styles must live here because
// their generated ͼ-scoped class names are dynamic and cannot be targeted from external CSS;
// instead, proseHighlight uses the `class:` option to emit stable .cm-prose-* names for CSS to own.
//
// Usage:
//   <div data-controller="codemirror-editor"
//        data-codemirror-editor-language-value="python">
//     <textarea data-codemirror-editor-target="hidden" class="hidden"></textarea>
//     <div data-codemirror-editor-target="editor"></div>
//   </div>
export default class extends Controller {
  static targets = ["hidden", "editor"]
  static values = {
    content: { type: String, default: "" },
    lineWrap: { type: Boolean, default: true },
    readonly: { type: Boolean, default: false },
    language: { type: String, default: "" }
  }

  connect() {
    this.initEditor()
  }

  async initEditor() {
    const {
      EditorView,
      EditorState,
      keymap,
      syntaxHighlighting,
      defaultHighlightStyle,
      HighlightStyle,
      tags,
      indentOnInput,
      bracketMatching,
      closeBrackets,
      closeBracketsKeymap,
      autocompletion,
      highlightActiveLine,
      highlightActiveLineGutter,
      highlightSelectionMatches,
      drawSelection,
      lineNumbers,
      foldGutter,
      foldKeymap,
      history,
      historyKeymap,
      defaultKeymap,
      indentWithTab,
      indentService,
      livePreview,
      oneDark,
      Compartment,
      syntaxTree
    } = await import("codemirror-base")

    // Prose typography for the markdown editor — assigns stable .cm-prose-* class names
    // to syntax tokens so codemirror.css can style them with Tailwind utilities.
    // Scoped to the markdown path only (code language editors don't need prose type).
    const proseHighlight = HighlightStyle.define([
      { tag: tags.heading1,  class: "cm-prose-h1" },
      { tag: tags.heading2,  class: "cm-prose-h2" },
      { tag: tags.heading3,  class: "cm-prose-h3" },
      { tag: tags.heading4,  class: "cm-prose-h4" },
      { tag: tags.heading5,  class: "cm-prose-h5" },
      { tag: tags.heading6,  class: "cm-prose-h6" },
      { tag: tags.content,             class: "cm-prose-body" },
      { tag: tags.list,                class: "cm-prose-body" },
      { tag: tags.processingInstruction, class: "cm-prose-list-mark" },
      { tag: tags.emphasis,            class: "cm-prose-em" },
      { tag: tags.strong,    class: "cm-prose-strong" },
      { tag: tags.link,      class: "cm-prose-link" },
      { tag: tags.url,       class: "cm-prose-url" },
      { tag: tags.monospace, class: "cm-prose-code" },
      { tag: tags.meta,      class: "cm-prose-meta" },
    ])

    const syncToHidden = EditorView.updateListener.of((update) => {
      if (update.docChanged) {
        this.hiddenTarget.value = update.state.doc.toString()
        // Dispatch input event so Rails form knows content changed
        this.hiddenTarget.dispatchEvent(new Event("input", { bubbles: true }))
      }
    })

    // Detect dark mode
    const isDark = document.documentElement.classList.contains("dark")

    const editingExtensions = this.readonlyValue ? [] : [
      history(),
      indentOnInput(),
      bracketMatching(),
      closeBrackets(),
      autocompletion(),
      keymap.of([
        ...closeBracketsKeymap,
        ...defaultKeymap,
        ...historyKeymap,
        ...foldKeymap,
        indentWithTab,
        // Markdown shortcuts
        { key: "Mod-b", run: (view) => this.wrapSelection(view, "**", "**") },
        { key: "Mod-i", run: (view) => this.wrapSelection(view, "*", "*") },
        { key: "Mod-k", run: (view) => this.wrapSelection(view, "[", "](url)") },
      ]),
      syncToHidden,
    ]

    // Library link helpers — resolve markdown links and wikilinks the way
    // ContentLinkResolver reads them first, the standard way, which works
    // because the page URL *is* the library path: /<library>/<folders>/<name>.
    // No slugifying (a name is the string the person typed) and no list of
    // system folders (there are none — the library is one namespace).
    //
    // The resolver's fallbacks (a path from the library root, a unique name
    // anywhere) need to know what is there, which the browser does not: a link
    // that may need one carries the file it is written in and itself (?from=,
    // ?link=), and where the standard reading finds nothing the server reads
    // it as the resolver does and redirects (LibraryController#follow_link).
    const librarySlug = () => window.location.pathname.split("/").filter(Boolean)[0] ?? ""

    // The absolute URL of a library path, or null for anything that is not one
    // (a URL with a scheme, a protocol-relative //host, an anchor). target may be
    // URL-encoded (markdown links) or plain text (wikilinks) — both handled.
    const libraryUrl = (target) => {
      const trimmed = target.trim()
      if (!trimmed || /^[a-z][a-z0-9+.-]*:|^\/\//i.test(trimmed) || trimmed.startsWith("#")) return null

      let navigateTo
      let fallback = false
      if (trimmed.startsWith("./") || trimmed.startsWith("../")) {
        // Explicitly relative: the page URL mirrors the library, so the browser
        // already resolves this correctly against the current location.
        navigateTo = trimmed
      } else if (trimmed.startsWith("/")) {
        // Leading slash means "from the library root".
        navigateTo = `/${librarySlug()}${trimmed}`
      } else if (trimmed.includes("/")) {
        // Multi-segment with no prefix: from this file's folder, as markdown
        // reads it, else from the library root, as Obsidian writes one.
        navigateTo = `./${trimmed}`
        fallback = true
      } else {
        // Bare leaf: a sibling, else a unique name anywhere. Obsidian omits
        // the extension, and so does the resolver's leaf lookup, so put it back.
        navigateTo = "./" + (trimmed.includes(".") ? trimmed : `${trimmed}.md`)
        fallback = true
      }

      const url = new URL(navigateTo, window.location.href)
      if (fallback) {
        const from = decodeURIComponent(window.location.pathname.split("/").filter(Boolean).slice(1).join("/"))
        url.searchParams.set("from", from)
        url.searchParams.set("link", trimmed)
      }
      return url.href
    }

    // Shared navigation for markdown links and wikilinks, in the prose and in
    // a rendered table. A link into the library opens in the page's own pane,
    // as a link in the sidebar does, and in a new tab only when asked for one
    // (Cmd or Ctrl on a read-only page, Shift anywhere). A link out of the
    // library always opens in a new tab, leaving the library where it was.
    const openLibraryLink = (rawTarget, event) => {
      const trimmed = rawTarget.trim()
      if (/^(https?:\/\/|mailto:|\/\/|ftp:\/\/|data:)/i.test(trimmed)) {
        window.open(trimmed, "_blank", "noopener,noreferrer")
        return
      }
      const url = libraryUrl(trimmed)
      if (!url) return
      const newTab = event.shiftKey || (this.readonlyValue && (event.metaKey || event.ctrlKey))
      if (newTab) {
        window.open(url, "_blank", "noopener,noreferrer")
        return
      }
      const frame = this.element.closest("turbo-frame#main_content") ?? document.getElementById("main_content")
      if (frame) navigateFrameElement(frame, url)
      else Turbo.visit(url)
    }

    // A library image's bytes: the file's own page asked for in download mode,
    // which serves an attachment inline. Same-origin only; live preview never
    // draws anything else (engines/factorin_library/vendor/codemirror/live_preview/images.js says why).
    const resolveImage = (target) => {
      const url = libraryUrl(target)
      if (!url) return null
      const bytes = new URL(url)
      if (bytes.origin !== window.location.origin) return null
      bytes.searchParams.set("mode", "download")
      return bytes.href
    }

    // Where in the document a click landed: on a link, read from the link's
    // element. posAtCoords reads CodeMirror's line heights, which go stale
    // once wrapped lines are drawn taller than it measured, and then answers
    // a line below the one under the pointer: a short link far down a note
    // was missed. Anywhere else the coordinates decide, so a click beside a
    // link is not taken for one.
    const clickedPos = (view, event) => {
      const link = event.target instanceof Element && event.target.closest(".cm-prose-link")
      if (link && view.contentDOM.contains(link)) return view.posAtDOM(link, 0)
      return view.posAtCoords({ x: event.clientX, y: event.clientY })
    }

    // Open links on click. In edit mode requires Cmd/Ctrl (VS Code convention).
    // A rendered table is a widget, not text, so a link in one names its
    // target on the element (data-link-target, table_widget.js).
    const linkClickHandler = EditorView.domEventHandlers({
      click(event, view) {
        if (!view.state.readOnly && !event.metaKey && !event.ctrlKey) return false
        const tableLink = event.target instanceof Element && event.target.closest(".cm-md-table [data-link-target]")
        if (tableLink) {
          openLibraryLink(tableLink.dataset.linkTarget, event)
          event.preventDefault()
          return true
        }
        const pos = clickedPos(view, event)
        if (pos === null) return false

        const node = syntaxTree(view.state).resolveInner(pos, 1)

        // Standard markdown link: [text](url)
        let linkNode = node
        while (linkNode.name !== "Link" && linkNode.parent) linkNode = linkNode.parent
        if (linkNode.name === "Link") {
          const urlNode = linkNode.getChild("URL")
          if (!urlNode) return false
          const url = view.state.sliceDoc(urlNode.from, urlNode.to)
          if (!url) return false
          openLibraryLink(url, event)
          event.preventDefault()
          return true
        }

        // Wikilink: [[target]] or [[target|alias]]
        let wikiNode = node
        while (wikiNode.name !== "WikiLink" && wikiNode.parent) wikiNode = wikiNode.parent
        if (wikiNode.name === "WikiLink") {
          const targetNode = wikiNode.getChild("WikiLinkTarget")
          if (!targetNode) return false
          const target = view.state.sliceDoc(targetNode.from, targetNode.to)
          if (!target.trim()) return false
          openLibraryLink(target, event)
          event.preventDefault()
          return true
        }

        return false
      }
    })

    const extensions = [
      lineNumbers(),
      ...(this.readonlyValue ? [] : [highlightActiveLineGutter()]),
      foldGutter(),
      // drawSelection paints CM's own selection and suppresses the native one. In readonly
      // the view is non-editable, so CM's selection never tracks mouse drags — fall back to
      // the browser's native selection highlight so the content stays copy-selectable.
      ...(this.readonlyValue ? [] : [drawSelection()]),
      ...(this.readonlyValue ? [] : [highlightActiveLine()]),
      highlightSelectionMatches(),
      syntaxHighlighting(defaultHighlightStyle, { fallback: true }),
      ...(this.lineWrapValue ? [EditorView.lineWrapping] : []),
      ...(this.readonlyValue ? [
        EditorState.readOnly.of(true),
        // editable:false drops contenteditable, so no caret appears and clicking can't
        // place a cursor — the content reads as static text while staying selectable for
        // copy. readOnly alone leaves contenteditable on, which would surface a cursor
        // and let live preview reveal "##"/emphasis marks under the click.
        EditorView.editable.of(false),
      ] : []),
      linkClickHandler,
      ...editingExtensions,
    ]

    // Theme compartment — allows hot-swapping the dark theme when dark mode toggles.
    // The markdown (live preview) editor skips oneDark entirely: its token colors fight
    // the cm-prose-* CSS-var system. Instead it uses a minimal dark theme that only
    // sets cursor/selection colors, leaving all syntax coloring to proseHighlight + CSS.
    const proseDarkTheme = EditorView.theme({
      ".cm-cursor, .cm-dropCursor": { borderLeftColor: "rgba(255,255,255,0.75)" },
      "&.cm-focused > .cm-scroller > .cm-selectionLayer .cm-selectionBackground, .cm-selectionBackground, .cm-content ::selection": {
        backgroundColor: "rgba(255,255,255,0.12)"
      },
    }, { dark: true })

    this.themeCompartment = new Compartment()

    // Language selection: live preview for markdown files, specific language pack for known
    // extensions, plain text (no extension) for unknown/new files.
    const lang = this.languageValue
    this.darkTheme = lang === "markdown" ? proseDarkTheme : oneDark
    extensions.push(this.themeCompartment.of(isDark ? this.darkTheme : []))

    if (lang === "markdown") {
      // Every live-preview rule — hidden marks, rendered blocks, bullets, task
      // checkboxes, wikilinks, tables — lives in engines/factorin_library/vendor/codemirror/live_preview/.
      // A read-only editor (editable false, above) never reveals source.
      extensions.push(livePreview({ resolveImage }))
      extensions.push(syntaxHighlighting(proseHighlight))
    } else {
      const langExtensions = await this.loadLanguage(lang, indentService)
      if (langExtensions) {
        extensions.push(...(Array.isArray(langExtensions) ? langExtensions : [langExtensions]))
      }
    }

    const initialContent = this.hiddenTarget.value || this.contentValue || ""

    // A page Turbo restores from its cache comes back with the editor it was
    // showing, as dead markup, so the mount is emptied here. It is not emptied
    // on turbo:before-cache: a frame navigation that advances the address bar
    // fires that on a page that stays, after the frame's new editor is drawn.
    this.editorTarget.replaceChildren()
    this.view = new EditorView({
      state: EditorState.create({
        doc: initialContent,
        extensions,
        // Park cursor at end-of-doc in readonly mode so it doesn't overlap any
        // heading/inline node at position 0.
        ...(this.readonlyValue && { selection: { anchor: initialContent.length } })
      }),
      parent: this.editorTarget
    })

    // Observe dark class changes on <html> and reconfigure the theme compartment
    this.themeObserver = new MutationObserver(() => {
      if (!this.view || !this.themeCompartment) return
      const isDarkNow = document.documentElement.classList.contains("dark")
      this.view.dispatch({
        effects: this.themeCompartment.reconfigure(isDarkNow ? this.darkTheme : [])
      })
    })
    this.themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] })
  }

  disconnect() {
    this.themeObserver?.disconnect()
    if (this.view) {
      this.view.destroy()
      this.view = null
    }
  }

  // Wrap current selection with before/after markers (for bold, italic, link shortcuts)
  wrapSelection(view, before, after) {
    const { from, to } = view.state.selection.main
    const selected = view.state.sliceDoc(from, to)
    const replacement = before + (selected || "text") + after

    view.dispatch({
      changes: { from, to, insert: replacement },
      selection: {
        anchor: from + before.length,
        head: from + before.length + (selected || "text").length
      }
    })
    return true
  }

  async loadLanguage(lang, indentService) {
    if (!lang) return null

    const langMap = {
      javascript: "javascript",
      typescript: "javascript",
      jsx: "javascript",
      tsx: "javascript",
      python: "python",
      ruby: "ruby",
      html: "html",
      css: "css",
      scss: "css",
      sass: "css",
      json: "json",
      xml: "xml",
      yaml: "yaml",
      sql: "sql",
      rust: "rust",
      go: "go",
      java: "java",
      kotlin: "java",
      cpp: "cpp",
      c: "cpp",
      csharp: "java",
      php: "php",
      bash: "bash",
      docker: "docker",
      swift: "swift",
      erb: "html"
    }

    const exportName = langMap[lang]
    if (!exportName) return null

    try {
      const langs = await import("codemirror-langs")
      const langFn = langs[exportName]
      if (langFn) {
        let ext
        if (lang === "typescript" || lang === "tsx") {
          ext = langFn({ typescript: true, jsx: lang === "tsx" })
        } else if (lang === "jsx") {
          ext = langFn({ jsx: true })
        } else {
          ext = langFn()
        }

        // YAML's continuedIndent computes: lineIndent(nodeStart) + context.unit
        // With the default indentUnit of "\t" (length 1), this gives 2+1=3 instead of 2.
        // Override with a simple "match previous line, +2 after a bare key:" rule.
        if (lang === "yaml" && indentService) {
          const yamlIndent = indentService.of((context, pos) => {
            const line = context.state.doc.lineAt(pos)
            if (line.number <= 1) return null
            const prev = context.state.doc.line(line.number - 1)
            const prevIndent = /^(\s*)/.exec(prev.text)[1].length
            // Auto-indent one level deeper after a bare mapping key (e.g. "en:")
            if (/:\s*$/.test(prev.text.trimEnd())) return prevIndent + 2
            return prevIndent
          })
          return [ext, yamlIndent]
        }

        return ext
      }
    } catch (e) {
      console.warn(`CodeMirror: Failed to load language "${lang}"`, e)
    }

    return null
  }

  // Insert text at the current cursor position.
  // Called externally by the content-link controller.
  insertAtCursor(text) {
    if (!this.view) return

    const { from, to } = this.view.state.selection.main
    this.view.dispatch({
      changes: { from, to, insert: text }
    })
    this.view.focus()
  }
}
