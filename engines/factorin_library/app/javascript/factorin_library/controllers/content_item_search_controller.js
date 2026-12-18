import { Controller } from "@hotwired/stimulus"
import { request, ACCEPT_JSON } from "factorin_library/fetch_request"
import { t, exists } from "factorin_library/i18n"

// Searches the library for a prompt, a skill or a place, and keeps what is
// picked: one item, or several as chips.
//
//   <div data-controller="content-item-search"
//        data-content-item-search-url-value="/acme/prompts/search"
//        data-content-item-search-content-type-value="prompt">…</div>
//
// `params` adds query parameters of the caller's to every search.
//
// contentType "home" picks a folder or a file by its library path: the path is what selectedId holds, nothing further is
// fetched, and a "home-selected" event says it changed. Typing clears it, so
// the form never sends a path the input no longer shows.
export default class extends Controller {
  static targets = ["input", "results", "selectedId", "selectedIds", "chips", "chipTemplate"]
  static values = {
    url: String,           // Search endpoint
    params: Object,        // Further query parameters the endpoint scopes by, sent with every search
    multiple: Boolean,     // false=single, true=multi
    contentType: String    // "prompt", "skill" or "home" (for event naming)
  }

  connect() {
    this.timeout = null
    this.selectedItems = new Map() // id -> {id, title, slug, path}

    // Initialize from existing selectedIds if in multi-select mode
    if (this.multipleValue && this.hasSelectedIdsTarget) {
      try {
        const existingIds = JSON.parse(this.selectedIdsTarget.value || '[]')
        // Note: We'll populate selectedItems from existing chips in the DOM
        this.element.querySelectorAll('[data-item-id]').forEach(chip => {
          const id = chip.dataset.itemId
          const title = chip.querySelector('.item-title')?.textContent || ''
          if (existingIds.includes(id)) {
            this.selectedItems.set(id, { id, title, slug: '', path: '' })
          }
        })
      } catch (e) {
        console.error('Error parsing existing selected IDs:', e)
      }
    }

    if (this.multipleValue && this.contentTypeValue === 'skill') {
      this.boundHandlePromptSelected = this.handlePromptSelected.bind(this)
      document.addEventListener("prompt-selected", this.boundHandlePromptSelected)
    }
  }

  disconnect() {
    if (this.boundHandlePromptSelected) {
      document.removeEventListener("prompt-selected", this.boundHandlePromptSelected)
    }
  }

  search() {
    clearTimeout(this.timeout)
    if (this.contentTypeValue === 'home' && this.hasSelectedIdTarget) {
      this.selectedIdTarget.value = ''
    }

    const query = this.inputTarget.value.trim()

    if (query.length < 2) {
      this.resultsTarget.innerHTML = ''
      this.resultsTarget.classList.add('hidden')
      return
    }

    this.timeout = setTimeout(() => {
      this.fetchItems(query)
    }, 300)
  }

  async fetchItems(query) {
    const url = new URL(this.urlValue, window.location.origin)
    url.searchParams.set('q', query)
    for (const [name, value] of Object.entries(this.paramsValue)) {
      url.searchParams.set(name, value)
    }

    try {
      const response = await request(url, { accept: ACCEPT_JSON })

      const data = await response.json()
      this.displayResults(data)
    } catch (error) {
      console.error(`Error fetching ${this.contentTypeValue}s:`, error)
    }
  }

  displayResults(data) {
    const items = data[`${this.contentTypeValue}s`] || []

    if (items.length === 0) {
 this.resultsTarget.innerHTML = `<div class="p-2 text-body-md text-muted-foreground">${this.escapeHtml(this.noResultsText())}</div>`
      this.resultsTarget.classList.remove('hidden')
      return
    }

    let html = '<div class="max-h-64 overflow-y-auto">'

    // A flat list of the library's own prompts or skills.
    items.forEach(item => {
      html += this.itemHtml(item)
    })

    html += '</div>'
    this.resultsTarget.innerHTML = html
    this.resultsTarget.classList.remove('hidden')
  }

  // "No skills found", by the kind searched; a kind the locale does not name
  // reads "No …s found".
  noResultsText() {
    const key = `content_item_search.no_results.${this.contentTypeValue}`
    return exists(key) ? t(key) : t("content_item_search.no_results.other", { type: this.contentTypeValue })
  }

  itemName(item) {
    return item.label || item.name || item.title || ''
  }

  // The folder a result sits in, or "" at the library root. Only the folder —
  // the filename is already the line above, and repeating it just makes the
  // row longer. Two prompts called Summarize are told apart by where they are,
  // which is exactly what this shows.
  itemFolder(item) {
    const libraryPath = item.library_path || ''
    if (!libraryPath) return ''

    const parts = libraryPath.split('/')
    parts.pop()
    return parts.join('/')
  }

  itemHtml(item) {
    const isSelected = this.selectedItems.has(item.id)
    const selectedClass = isSelected ? 'is-selected' : ''

    return `
      <div class="p-2 hover:bg-muted cursor-pointer border-b border-border last:border-0 ${selectedClass}"
           data-action="click->content-item-search#selectItem"
           data-item-id="${item.id}"
           data-item-content-item-id="${item.content_item_id || ''}"
           data-item-title="${this.escapeHtml(this.itemName(item))}"
           data-item-path="${item.path}">
 <div class="font-medium text-label-md text-foreground">
          ${this.escapeHtml(this.itemName(item))}
        </div>
        ${this.itemFolderHtml(item)}
      </div>
    `
  }

  itemFolderHtml(item) {
    const folder = this.itemFolder(item)
    if (!folder) return ''

    return `
 <div class="text-body-sm text-muted-foreground truncate">
        ${this.escapeHtml(folder)}
      </div>
    `
  }

  selectItem(event) {
    const item = event.currentTarget
    const itemData = {
      id: item.dataset.itemId,
      contentItemId: item.dataset.itemContentItemId,
      title: item.dataset.itemTitle,
      path: item.dataset.itemPath
    }

    if (this.multipleValue) {
      this.selectMultiple(itemData)
    } else {
      this.selectSingle(itemData)
    }
  }

  selectSingle(item) {
    if (this.contentTypeValue === 'home') {
      this.inputTarget.value = item.path
      this.selectedIdTarget.value = item.path
      this.resultsTarget.classList.add('hidden')
      this.element.dispatchEvent(new CustomEvent('home-selected', { detail: { path: item.path }, bubbles: true }))
      return
    }

    // Synchronously apply title and content_item_id so the form can be
    // submitted immediately without racing the async fetchItem request.
    this.inputTarget.value = item.title
    this.resultsTarget.classList.add('hidden')
    if (this.hasSelectedIdTarget && item.contentItemId) {
      this.selectedIdTarget.value = item.contentItemId
    }
    // Still fetch full data to fire skill-loading and model-tier events.
    this.fetchItem(item.path)
  }

  selectMultiple(item) {
    // Don't allow duplicates
    if (this.selectedItems.has(item.id)) {
      return
    }

    // Add to selected items
    this.selectedItems.set(item.id, item)

    // Add chip
    this.addChip(item)

    // Update hidden field
    this.updateSelectedIds()

    // Clear input
    this.inputTarget.value = ''
    this.resultsTarget.classList.add('hidden')

    // Dispatch event
    this.dispatchSelectionEvent()
  }

  addChip(item) {
    if (!this.hasChipsTarget || !this.hasChipTemplateTarget) return

    const wrapper = document.createElement('div')
    wrapper.innerHTML = this.chipTemplateTarget.innerHTML
      .replaceAll('__ITEM_ID__', item.id)
      .replaceAll('__ITEM_TITLE__', this.escapeHtml(item.title))
    this.chipsTarget.appendChild(wrapper.firstElementChild)
  }

  removeChip(event) {
    event.preventDefault()
    event.stopPropagation()

    const chip = event.target.closest('[data-item-id]')
    if (!chip) return

    const itemId = chip.dataset.itemId

    // Remove from selected items
    this.selectedItems.delete(itemId)

    // Remove chip from DOM
    chip.remove()

    // Update hidden field
    this.updateSelectedIds()

    // Dispatch event
    this.dispatchSelectionEvent()
  }

  updateSelectedIds() {
    if (!this.hasSelectedIdsTarget) return

    const ids = Array.from(this.selectedItems.keys())
    this.selectedIdsTarget.value = JSON.stringify(ids)
  }

  async fetchItem(path) {
    const url = new URL(path, window.location.origin)

    try {
      const response = await request(url, { accept: ACCEPT_JSON })

      const data = await response.json()
      this.setItem(data)
    } catch (error) {
      console.error(`Error fetching ${this.contentTypeValue}:`, error)
    }
  }

  setItem(item) {
    this.inputTarget.value = this.itemName(item)
    if (this.hasSelectedIdTarget) {
      this.selectedIdTarget.value = item.id
    }
    this.resultsTarget.classList.add('hidden')

    // Dispatch content-type-specific event
    if (this.contentTypeValue === 'prompt') {
      this.element.dispatchEvent(new CustomEvent('prompt-selected', {
        detail: {
          promptId: item.id,
          requiredSkills: item.required_skills || []
        },
        bubbles: true
      }))

      this.element.dispatchEvent(new CustomEvent('prompt-model-tier-changed', {
        detail: {
          defaultModelTier: item.default_model_tier ?? 1
        },
        bubbles: true
      }))
    }
  }

  handlePromptSelected(event) {
    const sourceForm = event.target.closest("form")
    if (!sourceForm || !sourceForm.contains(this.element)) return

    const requiredSkills = event.detail?.requiredSkills || []
    if (requiredSkills.length === 0) return

    requiredSkills.forEach(skill => {
      if (!this.selectedItems.has(skill.id)) {
        const title = this.itemName(skill)
        this.selectedItems.set(skill.id, { id: skill.id, title: title, path: '' })
        this.addChip({ id: skill.id, title: title })
      }
    })
    this.updateSelectedIds()
    this.dispatchSelectionEvent()
  }

  dispatchSelectionEvent() {
    const eventName = this.multipleValue ?
      `${this.contentTypeValue}s-changed` :
      `${this.contentTypeValue}-selected`

    this.element.dispatchEvent(new CustomEvent(eventName, {
      detail: {
        selectedItems: Array.from(this.selectedItems.values())
      },
      bubbles: true
    }))
  }

  escapeHtml(text) {
    const div = document.createElement('div')
    div.textContent = text
    return div.innerHTML
  }

  hideResults() {
    setTimeout(() => {
      this.resultsTarget.classList.add('hidden')
    }, 200)
  }
}
