import { Controller } from "@hotwired/stimulus"

// Find-as-you-type filtering for Ui::ResourceListComponent rows.
// Rows carry their searchable text in data-filter-text; no HTML is built here.
export default class extends Controller {
  static targets = ["input", "row", "blank"]

  filter() {
    const query = this.inputTarget.value.trim().toLowerCase()
    let visible = 0
    this.rowTargets.forEach((row) => {
      const match = (row.dataset.filterText || "").includes(query)
      row.hidden = !match
      if (match) visible++
    })
    if (this.hasBlankTarget) this.blankTarget.hidden = visible > 0
  }
}
