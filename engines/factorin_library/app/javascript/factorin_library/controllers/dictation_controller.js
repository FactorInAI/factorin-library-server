import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Dictation into the markdown editor: speech becomes text at the cursor, as
// the browser recognizes it on this device. Audio never leaves the device, so
// the button is drawn only where the browser can promise that
// (SpeechRecognition.available with processLocally); everywhere else the
// system's own dictation (Fn twice on a Mac, Win+H on Windows, a keyboard's
// microphone on a phone) types into the editor as a keyboard does.
//
// It sits on the codemirror-editor controller's element and writes through
// that controller's view.
//
//   <div data-controller="codemirror-editor dictation">
//     <button type="button" hidden data-dictation-target="button" data-action="dictation#toggle">…</button>
//     <span hidden data-dictation-target="status"></span>
//     …the editor…
//   </div>
//
// A language pack the browser has not downloaded yet is installed on the
// first press (the press is the gesture install asks for), then listening
// starts. Beside the button, t("dictation.listening") says it is on, and what has not
// settled yet takes its place; only settled text goes into the document, one
// undo step per phrase.
export default class extends Controller {
  static targets = ["button", "status"]

  async connect() {
    this.Recognition = window.SpeechRecognition || window.webkitSpeechRecognition
    this.lang = document.documentElement.lang || navigator.language || "en-US"
    if (!this.Recognition?.available) return

    try {
      const availability = await this.Recognition.available({ langs: [this.lang], processLocally: true })
      if (availability === "unavailable") return
      this.installed = availability === "available"
      this.buttonTarget.hidden = false
    } catch {
      // A browser that has the method but refuses the question offers nothing.
    }
  }

  disconnect() {
    this.#stop()
  }

  async toggle() {
    if (this.recognition) {
      this.#stop()
      return
    }

    if (!this.installed) {
      this.#status(t("dictation.downloading"))
      try {
        this.installed = await this.Recognition.install({ langs: [this.lang], processLocally: true })
      } catch {
        this.installed = false
      }
      if (!this.installed) {
        this.#status("")
        return
      }
    }

    this.#start()
  }

  #start() {
    const recognition = new this.Recognition()
    recognition.lang = this.lang
    recognition.processLocally = true
    recognition.continuous = true
    recognition.interimResults = true

    recognition.onresult = (event) => {
      let pending = ""
      for (let i = event.resultIndex; i < event.results.length; i++) {
        const result = event.results[i]
        if (result.isFinal) {
          this.#insert(result[0].transcript)
        } else {
          pending += result[0].transcript
        }
      }
      this.#status(pending.trim() || t("dictation.listening"))
    }
    recognition.onerror = () => this.#stop()
    recognition.onend = () => { if (this.recognition === recognition) this.#stop() }

    this.recognition = recognition
    recognition.start()
    this.buttonTarget.setAttribute("aria-pressed", "true")
    this.#status(t("dictation.listening"))
  }

  #stop() {
    const recognition = this.recognition
    this.recognition = null
    recognition?.stop()
    if (this.hasButtonTarget) this.buttonTarget.setAttribute("aria-pressed", "false")
    this.#status("")
  }

  // A phrase at the cursor, a space set before it when it would run into the
  // word ahead.
  #insert(transcript) {
    const view = this.#editor()?.view
    const text = transcript.trim()
    if (!view || !text) return

    const { from, to } = view.state.selection.main
    const before = from > 0 ? view.state.sliceDoc(from - 1, from) : ""
    const insert = (before && !/\s/.test(before) ? " " : "") + text
    view.dispatch({ changes: { from, to, insert }, selection: { anchor: from + insert.length }, scrollIntoView: true })
  }

  #editor() {
    return this.application.getControllerForElementAndIdentifier(this.element, "codemirror-editor")
  }

  #status(text) {
    if (!this.hasStatusTarget) return
    this.statusTarget.textContent = text
    this.statusTarget.hidden = !text
  }
}
