import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Generic Tailwind Plus listbox — styled drop-in for a native <select>.
//
// Targets:
//   input    – hidden <input> carrying the selected value
//   trigger  – button that opens/closes the panel
//   display  – container inside trigger showing the current selection
//   options  – the <ul> panel (toggled hidden)
//   option   – each selectable <li> (multiple)
//   content  – icon+label container inside each <li>; cloned into display on select
//   sublabel – optional secondary text inside content, addressable by a parent
//              that renames it (a host's controller relabeling a default)
//   check    – checkmark element inside each <li> (multiple)
//   search   – optional filter <input> shown at the top of the panel
//   empty    – optional "No matches" row shown when a filter excludes everything
//
// Values:
//   searchable   – whether the panel renders a filter box (Boolean)
//   visibleLimit – cap on how many matching options are shown at once (Number, 0 = all)
//   placeholder  – what the trigger shows when nothing is selected (String)
//   required     – block the enclosing form's submit while nothing is selected (Boolean)
//
// Required is enforced here rather than by the platform, because the value
// rides on a hidden input and browsers exempt those from constraint
// validation — a `required` attribute on it is inert, and so is one on the
// trigger, which is a type="button". So the controller listens for its form's
// submit and stops it, and draws the message in the same place and style the
// component's `errors:` slot uses, so a client-side miss and a server-side one
// look alike.
//
// Filtering is client-side only (non-AJAX): every option stays in the DOM and is
// matched against its data-search haystack. Options hidden by a parent controller
// (via the `hidden` class) are left untouched, so this composes with a
// controller around it that narrows the options itself.
//
// Dispatches:
//   listbox:select — on user pick or programmatic selection; detail = { id, element },
//                    both null when the selection was cleared
export default class extends Controller {
  static targets = ["input", "trigger", "display", "options", "option", "content", "sublabel", "check", "search", "empty"]
  static values = { searchable: Boolean, visibleLimit: Number, placeholder: String, required: Boolean }

  static ERROR_CLASS = "listbox-required-error"

  connect() {
    this._boundClose = this._onDocumentClick.bind(this)
    this._boundKeydown = this._onKeydown.bind(this)
    this._boundScroll = this._onScroll.bind(this)
    this._adoptInputValue()

    if (this.requiredValue) {
      this._form = this.element.closest("form")
      if (this._form) {
        this._boundValidate = this._validateOnSubmit.bind(this)
        // Capture, so the check runs before a submit handler further out acts
        // on a form this listbox is about to stop.
        this._form.addEventListener("submit", this._boundValidate, { capture: true })
      }
    }
  }

  disconnect() {
    document.removeEventListener("click", this._boundClose)
    document.removeEventListener("keydown", this._boundKeydown)
    document.removeEventListener("scroll", this._boundScroll, { capture: true })
    if (this._form && this._boundValidate) {
      this._form.removeEventListener("submit", this._boundValidate, { capture: true })
    }
  }

  toggle(event) {
    event.stopPropagation()
    this.optionsTarget.classList.contains("hidden") ? this._open() : this._close()
  }

  select(event) {
    this._applySelection(event.currentTarget)
    this._close()
    this.dispatch("select", { detail: { id: event.currentTarget.dataset.id, element: event.currentTarget } })
  }

  // Called by other controllers to programmatically select an option by id.
  // `silent` skips the listbox:select event, for a parent that is reflecting a
  // state change it already made and must not hear it back as a new pick.
  selectById(id, { silent = false } = {}) {
    const li = this.optionTargets.find(o => String(o.dataset.id) === String(id))
    if (!li) return
    this._applySelection(li)
    if (!silent) this.dispatch("select", { detail: { id: li.dataset.id, element: li } })
  }

  // Called by other controllers to drop the selection: the hidden input goes
  // blank and the trigger shows the placeholder again, as on a fresh render
  // with nothing selected. `silent` as for selectById.
  clear({ silent = false } = {}) {
    if (this.selectedId === null && !this.inputTarget.value) return
    this.inputTarget.value = ""
    this.displayTarget.innerHTML = ""
    const placeholder = document.createElement("span")
    placeholder.className = "text-disabled-foreground"
    placeholder.textContent = this.placeholderValue
    this.displayTarget.appendChild(placeholder)
    this.optionTargets.forEach((opt) => {
      opt.setAttribute("aria-selected", "false")
      const check = opt.querySelector("[data-listbox-target='check']")
      if (check) check.classList.add("hidden")
    })
    if (!silent) this.dispatch("select", { detail: { id: null, element: null } })
  }

  // The current selection's id, or null when nothing is selected.
  get selectedId() {
    return this.optionTargets.find(o => o.getAttribute("aria-selected") === "true")?.dataset.id ?? null
  }

  // Fired on input in the search box — re-filters the visible options.
  filter() {
    this._applyFilter()
  }

  // Keyboard shortcuts while the search box is focused.
  searchKeydown(event) {
    if (event.key === "Enter") {
      // Never submit the surrounding form; pick the first visible match instead.
      event.preventDefault()
      const first = this.optionTargets.find(o => this._optionVisible(o))
      if (first) this.select({ currentTarget: first })
    } else if (event.key === "Escape") {
      this._close()
    }
  }

  // --- Private ---

  // A parent that clones this markup (json-schema-editor's row template) sets
  // the hidden input before the controller connects; catch the display up to it.
  _adoptInputValue() {
    const value = this.inputTarget.value
    if (!value) return
    const current = this.optionTargets.find(o => o.getAttribute("aria-selected") === "true")
    if (current?.dataset.value === value) return
    const li = this.optionTargets.find(o => o.dataset.value === value)
    if (li) this._applySelection(li)
  }

  _applySelection(li) {
    // data-value is what the row submits; it differs from data-id only when
    // several rows stand for one record (see Ui::ListboxComponent::Option).
    this.inputTarget.value = li.dataset.value ?? li.dataset.id
    this._clearRequiredError()

    const content = li.querySelector("[data-listbox-target='content']")
    if (content) this.displayTarget.innerHTML = content.outerHTML

    this.optionTargets.forEach((opt) => {
      const selected = opt === li
      opt.setAttribute("aria-selected", selected)
      const check = opt.querySelector("[data-listbox-target='check']")
      if (check) check.classList.toggle("hidden", !selected)
    })
  }

  _open() {
    const rect = this.triggerTarget.getBoundingClientRect()
    const ul = this.optionsTarget
    ul.style.left = `${rect.left}px`
    ul.style.width = `${rect.width}px`
    ul.classList.remove("hidden")
    this._place(rect)
    this.triggerTarget.setAttribute("aria-expanded", "true")
    document.addEventListener("click", this._boundClose)
    document.addEventListener("keydown", this._boundKeydown)
    document.addEventListener("scroll", this._boundScroll, { capture: true, passive: true })

    if (this._filterable) {
      if (this.hasSearchTarget) this.searchTarget.value = ""
      this._applyFilter()
      // A blinking cursor cues the user that they can type to find their target.
      if (this.hasSearchTarget) requestAnimationFrame(() => this.searchTarget.focus())
    }
  }

  _close() {
    const ul = this.optionsTarget
    ul.classList.add("hidden")
    ul.style.top = ul.style.bottom = ul.style.left = ul.style.width = ul.style.maxHeight = ""
    this.triggerTarget.setAttribute("aria-expanded", "false")
    document.removeEventListener("click", this._boundClose)
    document.removeEventListener("keydown", this._boundKeydown)
    document.removeEventListener("scroll", this._boundScroll, { capture: true })
  }

  // Below the trigger, as a native select opens, unless the panel does not fit
  // there and there is more room above: then above it. Either way it is no
  // taller than the room on its side, so a long list scrolls inside it rather
  // than running off the window. It closes on any scroll outside it
  // (_onScroll), so it never moves while open.
  _place(rect) {
    const ul = this.optionsTarget
    const gap = 4
    const margin = 8
    const height = Math.min(ul.scrollHeight, parseFloat(getComputedStyle(ul).maxHeight) || Infinity)
    const below = window.innerHeight - rect.bottom - gap - margin
    const above = rect.top - gap - margin
    const up = height > below && above > below

    ul.style.top = up ? "" : `${rect.bottom + gap}px`
    ul.style.bottom = up ? `${window.innerHeight - rect.top + gap}px` : ""
    ul.style.maxHeight = `${Math.max(Math.min(height, up ? above : below), 0)}px`
  }

  _onDocumentClick(event) {
    if (!this.element.contains(event.target)) this._close()
  }

  _onKeydown(event) {
    if (event.key === "Escape") this._close()
  }

  // Close if something outside the options panel scrolls (page, a parent container).
  // Scrolling within the options <ul> itself is excluded so the user can browse a
  // long list without the panel vanishing.
  _onScroll(event) {
    if (this.hasOptionsTarget && this.optionsTarget.contains(event.target)) return
    this._close()
  }

  // Whether this listbox should run client-side filtering / capping.
  get _filterable() {
    return this.searchableValue || (this.hasVisibleLimitValue && this.visibleLimitValue > 0)
  }

  // Shows options whose data-search haystack contains the query, capped to
  // visibleLimit. Options already hidden by a parent controller (the `hidden`
  // class) are skipped so we never resurrect a removed/irrelevant option.
  _applyFilter() {
    const query = (this.hasSearchTarget ? this.searchTarget.value : "").trim().toLowerCase()
    const limit = this.hasVisibleLimitValue && this.visibleLimitValue > 0 ? this.visibleLimitValue : Infinity
    let shown = 0

    this.optionTargets.forEach((opt) => {
      if (opt.classList.contains("hidden")) return
      const haystack = opt.dataset.search ?? opt.textContent.toLowerCase()
      const matches = query === "" || haystack.includes(query)
      const visible = matches && shown < limit
      opt.style.display = visible ? "" : "none"
      if (visible) shown++
    })

    if (this.hasEmptyTarget) this.emptyTarget.classList.toggle("hidden", shown > 0)
  }

  _optionVisible(opt) {
    return !opt.classList.contains("hidden") && opt.style.display !== "none"
  }

  // --- Required ---

  _validateOnSubmit(event) {
    // Asked again here: a form may lift `required` after connect (the
    // trigger form does, on a webhook).
    if (!this.requiredValue || this.inputTarget.value) return this._clearRequiredError()

    event.preventDefault()
    event.stopPropagation()
    this._showRequiredError()
    this.triggerTarget.focus()
  }

  _showRequiredError() {
    this.triggerTarget.setAttribute("aria-invalid", "true")
    this.triggerTarget.classList.remove("outline-border")
    this.triggerTarget.classList.add("outline-danger")
    if (this._errorEl) return

    const p = document.createElement("p")
    p.className = `text-body-sm text-danger mt-1 ${this.constructor.ERROR_CLASS}`
    p.textContent = t("listbox.required")
    this.element.appendChild(p)
  }

  _clearRequiredError() {
    this.triggerTarget.removeAttribute("aria-invalid")
    this.triggerTarget.classList.remove("outline-danger")
    this.triggerTarget.classList.add("outline-border")
    this._errorEl?.remove()
  }

  get _errorEl() {
    return this.element.querySelector(`.${this.constructor.ERROR_CLASS}`)
  }
}
