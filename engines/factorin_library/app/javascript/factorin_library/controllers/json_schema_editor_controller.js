import { Controller } from "@hotwired/stimulus"

// Connects to data-controller="json-schema-editor"
//
// Property rows are cloned from the <template data-target="rowTemplate"> element
// and have the __PROPERTY_ID__ token substituted before insertion. All other row
// HTML (labels, field names, etc.) is owned by the ERB template.
//
// The order of the rows is the order of the schema's properties, and so the
// order the inputs and outputs are shown in everywhere else. Each row carries
// up and down carets beside its remove button:
//
//   <button data-action="click->json-schema-editor#moveUp" data-property-id="3">
//   <button data-action="click->json-schema-editor#moveDown" data-property-id="3">
export default class extends Controller {
  static targets = ["propertiesContainer", "hiddenInput", "rowTemplate"]
  static values = {
    schema: Object,
    fieldName: String,
    label: { type: String, default: "Property" }
  }

  connect() {
    this.propertyIdCounter = 0
    if (this.hasSchemaValue && this.schemaValue && Object.keys(this.schemaValue).length > 0) {
      this.initializeFromSchema()
    }
    this.updateSchema()
  }

  initializeFromSchema() {
    const schema = this.schemaValue
    if (!schema.properties) return

    Object.entries(schema.properties).forEach(([name, property]) => {
      this.addPropertyWithData({
        name,
        type: property.type || "string",
        description: property.description || ""
      })
    })
  }

  addProperty(event) {
    event?.preventDefault()
    this.addPropertyWithData({ name: "", type: "string", description: "" })
  }

  addPropertyWithData(data) {
    const propertyId = this.propertyIdCounter++

    const html = this.rowTemplateTarget.innerHTML
      .replaceAll("__PROPERTY_ID__", propertyId)

    const wrapper = document.createElement("div")
    wrapper.innerHTML = html
    const row = wrapper.firstElementChild

    row.querySelector(".property-name").value = data.name
    // The type picker is a listbox; its controller connects after the row is
    // appended and adopts the value set on its hidden input here.
    row.querySelector(".property-type input[type='hidden']").value = data.type
    row.querySelector(".property-description").value = data.description

    this.propertiesContainerTarget.appendChild(row)
    this.refreshMoveButtons()
  }

  removeProperty(event) {
    event.preventDefault()
    const propertyId = event.currentTarget.dataset.propertyId
    this.propertiesContainerTarget
      .querySelector(`[data-property-id="${propertyId}"]`)
      ?.remove()
    this.refreshMoveButtons()
    this.updateSchema()
  }

  moveUp(event) {
    event.preventDefault()
    const row = this.rowFor(event)
    const previous = row?.previousElementSibling
    if (previous) previous.before(row)
    this.afterMove(event)
  }

  moveDown(event) {
    event.preventDefault()
    const row = this.rowFor(event)
    const next = row?.nextElementSibling
    if (next) next.after(row)
    this.afterMove(event)
  }

  rowFor(event) {
    const propertyId = event.currentTarget.dataset.propertyId
    return this.propertiesContainerTarget.querySelector(`.property-row[data-property-id="${propertyId}"]`)
  }

  afterMove(event) {
    this.refreshMoveButtons()
    this.updateSchema()
    // Keep focus on the caret pressed, so a row can be moved several places
    // from the keyboard; a caret that is now disabled hands focus to its row.
    const button = event.currentTarget
    if (button.disabled) button.closest(".property-row")?.querySelector(".property-name")?.focus()
    else button.focus()
  }

  // The first row cannot move up and the last cannot move down.
  refreshMoveButtons() {
    const rows = this.propertiesContainerTarget.querySelectorAll(".property-row")
    rows.forEach((row, index) => {
      const up = row.querySelector("[data-action*='moveUp']")
      const down = row.querySelector("[data-action*='moveDown']")
      if (up) up.disabled = index === 0
      if (down) down.disabled = index === rows.length - 1
    })
  }

  updateSchema() {
    this.hiddenInputTarget.value = JSON.stringify(this.buildSchemaFromUI())
  }

  buildSchemaFromUI() {
    const properties = {}

    this.propertiesContainerTarget.querySelectorAll(".property-row").forEach(row => {
      const name = row.querySelector(".property-name").value.trim()
      if (!name) return

      const type = row.querySelector(".property-type input[type='hidden']").value
      const description = row.querySelector(".property-description").value.trim()

      const def = { type }
      if (description) def.description = description
      if (type === "array") def.items = { type: "string" }

      properties[name] = def
    })

    if (Object.keys(properties).length === 0) return {}

    return { type: "object", properties, required: [] }
  }
}
