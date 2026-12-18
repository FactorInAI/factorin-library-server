import { Controller } from "@hotwired/stimulus"
import { navigateToFrame } from "factorin_library/turbo_streams"
import { readSetting, writeSetting, removeSetting, settingKeys } from "factorin_library/storage"
import { t } from "factorin_library/i18n"

// Unsaved text, kept in the browser: a form's fields as the person types them,
// so a reload or a crash does not lose them. "Draft" below means the text
// not yet saved.
//
//   <form data-controller="unsaved-text" data-unsaved-text-storage-key-value="note-…">
//
// Persists all tracked form fields (title, body, etc.) to browser storage (via the shared
// factorin_library/storage helper, under sub-key "draft:{storageKey}") as the user types and restores
// them on page load. Clears on submit (save) or cancel.
//
// The controller lives on the <form> element. Targets:
//   editor    — codemirror-editor wrapper div; change listener attaches to its hidden textarea
//   field     — plain <input>/<textarea> with data-unsaved-text-field="<name>"
//   indicator — element where "Draft saved / restored" messages are shown
//
// The editor target is expected to be the last target to connect in DOM order, so draft
// restoration runs there once all field targets are already present.
export default class extends Controller {
  static targets = ["editor", "field", "indicator"]
  static values = {
    storageKey: { type: String, default: "" },
    debounceMs: { type: Number, default: 500 }
  }
  static MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000 // 7 days

  initialize() {
    this.saveTimeout = null
    this._listeners = [] // { el, fn } pairs for cleanup
    this.editorTextarea = null
  }

  connect() {
    // Field-only forms (no CodeMirror editor, e.g. a plain textarea)
    // never reach editorTargetConnected, so restore here instead — deferred a
    // frame so all initial field targets have connected first.
    requestAnimationFrame(() => {
      if (!this.editorTextarea && this.fieldTargets.length > 0) this.restoreDraft()
    })
  }

  // A form taken off the page (a link followed from the editor) saves what was
  // typed since the last save, rather than dropping it with the timer.
  disconnect() {
    if (this.saveTimeout) {
      clearTimeout(this.saveTimeout)
      this.saveTimeout = null
      this.saveDraft()
    }
    this._listeners.forEach(({ el, fn }) => el.removeEventListener("input", fn))
    this._listeners = []
    this.editorTextarea = null
  }

  // Called by Stimulus when the editor target connects.
  // Runs after field targets (earlier in DOM order) have already connected, so
  // restoration here can read and write all targets at once.
  editorTargetConnected(editorEl) {
    const textarea = editorEl.querySelector('[data-codemirror-editor-target="hidden"]')
    if (!textarea) return

    this.editorTextarea = textarea
    this._addListener(textarea)
    this.restoreDraft()
  }

  // Called by Stimulus when a field target connects.
  // Only sets up the change listener; restoration is handled in editorTargetConnected.
  fieldTargetConnected(fieldEl) {
    this._addListener(fieldEl)
  }

  _addListener(el) {
    const fn = () => this.debouncedSave()
    el.addEventListener("input", fn)
    this._listeners.push({ el, fn })
  }

  // Debounced save
  debouncedSave() {
    if (this.saveTimeout) clearTimeout(this.saveTimeout)
    this.saveTimeout = setTimeout(() => this.saveDraft(), this.debounceMsValue)
  }

  // Save all tracked field values to storage
  saveDraft() {
    if (!this.storageKeyValue) return

    const fields = this._collectValues()
    const originalFields = this._collectOriginalValues()

    // Don't save if nothing differs from server content
    if (this._valuesEqual(fields, originalFields)) {
      this.clearDraft()
      return
    }

    const draft = { fields, originalFields, timestamp: new Date().toISOString() }
    if (writeSetting(this._subKey(), JSON.stringify(draft))) {
      this.showIndicator(t("unsaved_text.draft_saved"))
    } else {
      // Store full or disabled: sweep expired drafts to reclaim space. The next
      // debounced save then has room to land.
      this._cleanupOldDrafts()
    }
  }

  // Restore draft from storage
  restoreDraft() {
    if (!this.storageKeyValue) return

    const raw = readSetting(this._subKey())
    if (!raw) return

    try {
      const draft = JSON.parse(raw)

      // Guard against old storage format
      if (!draft.fields) { this.clearDraft(); return }

      // Age check
      if (Date.now() - new Date(draft.timestamp).getTime() > this.constructor.MAX_AGE_MS) {
        this.clearDraft()
        return
      }

      // Stale check: if server content has changed since draft was saved, discard.
      // Skipped for new records where originalFields is empty (nothing to compare against).
      if (draft.originalFields && Object.keys(draft.originalFields).length > 0) {
        const current = this._collectOriginalValues()
        if (!this._valuesEqual(draft.originalFields, current)) {
          this.clearDraft()
          return
        }
      }

      this._applyValues(draft.fields)
      this.showIndicator(t("unsaved_text.draft_restored"), 3000)
    } catch (e) {
      console.warn("Failed to restore draft:", e)
    }
  }

  // Clear draft — called on form submit via data-action="submit->unsaved-text#clearDraft"
  clearDraft() {
    if (this.saveTimeout) {
      clearTimeout(this.saveTimeout)
      this.saveTimeout = null
    }
    if (!this.storageKeyValue) return
    removeSetting(this._subKey())
  }

  // Clear draft and navigate. When navigateFrame + cancelUrl params are present,
  // prevents the default browser navigation and drives the frame directly — required
  // because Turbo's isHTML() check silently ignores data-turbo-frame on .txt URLs.
  discardDraft(event) {
    this.clearDraft()
    const { navigateFrame, cancelUrl } = event.params
    if (navigateFrame && cancelUrl) {
      event.preventDefault()
      navigateToFrame(navigateFrame, cancelUrl)
    }
  }

  // Clear draft and navigate back via Turbo.visit (fetches fresh, avoids stale snapshot restoration).
  // Falls back to the link's native href (javascript:history.back()) if no stored origin URL.
  discardDraftAndBack(event) {
    this.clearDraft()
    const originUrl = sessionStorage.getItem('factorin:navigationOriginUrl')
    if (originUrl) {
      sessionStorage.removeItem('factorin:navigationOriginUrl')
      event.preventDefault()
      Turbo.visit(originUrl, { action: 'replace' })
    }
    // No originUrl: let the link's default (javascript:history.back()) execute
  }

  // Show a temporary status message in the indicator element
  showIndicator(message, duration = 2000) {
    if (!this.hasIndicatorTarget) return
    this.indicatorTarget.textContent = message
    this.indicatorTarget.classList.remove("hidden")
    setTimeout(() => this.indicatorTarget.classList.add("hidden"), duration)
  }

  // --- Private helpers ---

  _collectValues() {
    const values = {}
    if (this.editorTextarea) values.body = this.editorTextarea.value
    this.fieldTargets.forEach(el => {
      const name = el.dataset.unsavedTextField
      if (name) values[name] = el.value
    })
    return values
  }

  _collectOriginalValues() {
    const values = {}
    if (this.editorTextarea) values.body = this.editorTextarea.defaultValue
    this.fieldTargets.forEach(el => {
      const name = el.dataset.unsavedTextField
      if (name) values[name] = el.defaultValue
    })
    return values
  }

  _applyValues(fields) {
    // Body → CodeMirror hidden textarea + view
    if (fields.body !== undefined && this.editorTextarea) {
      this.editorTextarea.value = fields.body
      this.editorTextarea.dispatchEvent(new Event("input", { bubbles: true }))

      // Update CodeMirror view directly if already initialized
      const editorController = this.application.getControllerForElementAndIdentifier(
        this.editorTarget, "codemirror-editor"
      )
      if (editorController?.view) {
        editorController.view.dispatch({
          changes: { from: 0, to: editorController.view.state.doc.length, insert: fields.body }
        })
      }
    }

    // Plain field targets (title, etc.)
    this.fieldTargets.forEach(el => {
      const name = el.dataset.unsavedTextField
      if (name && fields[name] !== undefined) el.value = fields[name]
    })
  }

  _valuesEqual(a, b) {
    return JSON.stringify(a) === JSON.stringify(b)
  }

  // Sub-key passed to the storage helper; it owns the "factorin:" namespace prefix.
  _subKey() {
    return `draft:${this.storageKeyValue}`
  }

  // Sweep every stored draft, dropping any that are expired or unparseable. Used to
  // reclaim space after a failed (quota-exceeded) write.
  _cleanupOldDrafts() {
    settingKeys("draft:").forEach(key => {
      try {
        const draft = JSON.parse(readSetting(key))
        if (Date.now() - new Date(draft.timestamp).getTime() > this.constructor.MAX_AGE_MS) {
          removeSetting(key)
        }
      } catch {
        removeSetting(key)
      }
    })
  }
}
