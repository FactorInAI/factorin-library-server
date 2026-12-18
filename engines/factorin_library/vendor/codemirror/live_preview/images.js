// Images in a document: ![alt](path) and Obsidian's ![[name.png]] draw as the
// image itself while the caret is elsewhere (rich_edit.js swaps them in).
//
// Only a library image is drawn: a relative or root-relative path, which the
// editor's resolver (the imageResolver facet, from codemirror_editor_controller.js)
// turns into this app's own URL for the file's bytes — same-origin and
// access-checked like any read.
//
// An absolute URL is never drawn, not even on a click. A document may be
// written by an AI app or a cloud run, and an image URL is requested the
// moment it renders, so a prompt injection could put data in one and send it
// to whoever owns the host. Loading it on a click only moves that request to
// the click. Such an image keeps its alt text, as does anything else that is
// not a library path (data:, javascript: and the rest).
//
// Elements are built with the DOM, never from HTML strings, so neither alt
// text nor a path can become markup.
import { WidgetType } from "@codemirror/view"
import { Facet } from "@codemirror/state"

// (target) => URL string for the file's bytes, or null when it is not a
// library path this page can resolve.
export const imageResolver = Facet.define({ combine: values => values[0] ?? null })

// The URL to draw a library image from, or null to leave the source as text.
export function imageUrl(state, target) {
  const trimmed = target.trim()
  // Any scheme (https:, data:, ...), a protocol-relative //host, or an anchor.
  if (!trimmed || /^[a-z][a-z0-9+.-]*:|^\/\//i.test(trimmed) || trimmed.startsWith("#")) return null
  return state.facet(imageResolver)?.(trimmed) ?? null
}

export class ImageWidget extends WidgetType {
  constructor(url, alt) {
    super()
    this.url = url
    this.alt = alt
  }

  eq(other) {
    return other.url === this.url && other.alt === this.alt
  }

  toDOM(view) {
    const wrapper = document.createElement("span")
    wrapper.className = "cm-md-image"
    const img = document.createElement("img")
    img.alt = this.alt
    img.decoding = "async"
    img.src = this.url
    // The line changes height once the image arrives, or shows the alt text
    // when it cannot be loaded.
    img.addEventListener("load", () => view.requestMeasure())
    img.addEventListener("error", () => {
      const fallback = document.createElement("span")
      fallback.className = "cm-md-image-missing"
      fallback.textContent = this.alt || this.url
      wrapper.replaceChildren(fallback)
      view.requestMeasure()
    })
    wrapper.append(img)
    return wrapper
  }

  // A click reaches the editor, which puts the caret there and so reveals the
  // source.
  ignoreEvent() { return false }
}

const IMAGE_FILE = /\.(png|jpe?g|gif|webp|avif|svg|bmp|ico)$/i

// For a ![[name]] embed: only an image file is drawn as one.
export function isImageName(name) {
  return IMAGE_FILE.test(name.split("|")[0].trim())
}
