import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Copies text when its element is clicked, then says so for a moment: the
// label reads "Copied" and a copy icon gives way to a check mark.
//
//   <button type="button" data-controller="clipboard" data-clipboard-text="https://example.com/mcp">
//     <span data-clipboard-icon="idle"><svg>…copy…</svg></span>
//     <span class="hidden" data-clipboard-icon="copied"><svg>…check…</svg></span>
//     Copy
//   </button>
//
// The controller listens for the click itself, so the trigger needs no
// data-action. What it copies, read at click time, the first one set winning:
//   data-clipboard-text   – the text itself
//   data-clipboard-path   – a path or URL, copied as an absolute URL
//   data-clipboard-target – a CSS selector; the element's value, or its text
//
// The label is the element marked data-clipboard-label if there is one, and
// otherwise the trigger's own text, leaving its other children alone. The
// icons are the two marked data-clipboard-icon, swapped with `hidden`; a
// trigger without them swaps no icon.
//
// Values:
//   successLabel – the label while the copy is confirmed (default "Copied")
//   resetAfter   – how long that lasts, in milliseconds (default 1500)
//
// The Clipboard API writes the text; where it is missing or refused, a
// selected textarea and execCommand do, placed inside an open <dialog> when
// the trigger is in one, since everything outside a modal dialog is inert. A
// copy that fails says nothing.
export default class extends Controller {
  static values = {
    successLabel: String,
    resetAfter: { type: Number, default: 1500 }
  }

  connect() {
    this.undoSteps = []
    this.clicked = (event) => this.copy(event)
    this.element.addEventListener("click", this.clicked)
  }

  disconnect() {
    this.element.removeEventListener("click", this.clicked)
    clearTimeout(this.resetTimer)
    this.restore()
  }

  async copy(event) {
    event?.preventDefault()

    const text = this.textToCopy()
    if (!text) return

    if (await this.write(text)) this.confirm()
  }

  // private

  textToCopy() {
    const { clipboardText, clipboardPath, clipboardTarget } = this.element.dataset

    if (clipboardText) return clipboardText
    if (clipboardPath) return new URL(clipboardPath, window.location.origin).href
    if (clipboardTarget) {
      const source = document.querySelector(clipboardTarget)
      if (!source) return ""
      return source.value ?? source.textContent.trim()
    }
    return ""
  }

  async write(text) {
    if (navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(text)
        return true
      } catch (error) {
        // Refused or not a secure context: fall through to the textarea.
      }
    }
    return this.writeWithTextarea(text)
  }

  writeWithTextarea(text) {
    const textarea = document.createElement("textarea")
    textarea.value = text
    textarea.setAttribute("readonly", "")
    // Named, and out of the accessibility tree, for the moment it exists: a
    // field with neither an id nor a name is one browsers report.
    textarea.name = "clipboard"
    textarea.setAttribute("aria-hidden", "true")
    textarea.style.cssText = "position:fixed;top:0;left:0;opacity:0;"

    const container = this.element.closest("dialog[open]") || document.body
    container.appendChild(textarea)
    textarea.select()

    let copied = false
    try {
      copied = document.execCommand("copy")
    } catch (error) {
      copied = false
    }
    textarea.remove()
    return copied
  }

  // Shows the success state, first undoing any earlier one, so a second click
  // restarts it and the label it remembers is the idle one.
  confirm() {
    clearTimeout(this.resetTimer)
    this.restore()
    this.undoSteps = []

    this.showCopiedIcon()
    this.showSuccessLabel()

    this.resetTimer = setTimeout(() => this.restore(), this.resetAfterValue)
  }

  showCopiedIcon() {
    const idle = this.element.querySelector('[data-clipboard-icon="idle"]')
    const copied = this.element.querySelector('[data-clipboard-icon="copied"]')
    if (!idle || !copied) return

    idle.classList.add("hidden")
    copied.classList.remove("hidden")
    this.undoSteps.push(() => {
      copied.classList.add("hidden")
      idle.classList.remove("hidden")
    })
  }

  // Replaces the label's words and keeps the whitespace around them.
  showSuccessLabel() {
    this.labelNodes().forEach((node) => {
      const original = node.textContent
      node.textContent = original.replace(original.trim(), () => this.successLabelValue || t("clipboard.copied"))
      this.undoSteps.push(() => { node.textContent = original })
    })
  }

  labelNodes() {
    const marked = this.element.querySelector("[data-clipboard-label]")
    if (marked) return [marked]

    return Array.from(this.element.childNodes).filter((node) => {
      return node.nodeType === Node.TEXT_NODE && node.textContent.trim() !== ""
    })
  }

  restore() {
    (this.undoSteps || []).forEach((undo) => undo())
    this.undoSteps = []
  }
}
