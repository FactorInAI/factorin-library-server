import { Controller } from "@hotwired/stimulus"
import { readSetting, writeSetting } from "factorin_library/storage"

export default class extends Controller {
  static targets = ["content"]
  static values = { storageKey: { type: String, default: "" } }

  connect() {
    if (this.storageKeyValue && readSetting(`collapsible:${this.storageKeyValue}`) === "open") {
      this.element.open = true
    }
  }

  toggle(event) {
    event.preventDefault()
    this.element.open ? this.#close() : this.#open()
  }

  #persist(open) {
    if (!this.storageKeyValue) return
    writeSetting(`collapsible:${this.storageKeyValue}`, open ? "open" : "closed")
  }

  #open() {
    this.element.open = true
    this.#persist(true)
    const el = this.contentTarget
    el.style.overflow = "hidden"
    el.style.height = "0px"
    requestAnimationFrame(() => requestAnimationFrame(() => {
      el.style.height = el.scrollHeight + "px"
      el.addEventListener("transitionend", () => {
        el.style.height = ""
        el.style.overflow = ""
      }, { once: true })
    }))
  }

  #close() {
    const el = this.contentTarget
    el.style.height = el.scrollHeight + "px"
    el.style.overflow = "hidden"
    requestAnimationFrame(() => requestAnimationFrame(() => {
      el.style.height = "0px"
      el.addEventListener("transitionend", () => {
        this.element.open = false
        this.#persist(false)
        el.style.height = ""
        el.style.overflow = ""
      }, { once: true })
    }))
  }
}
