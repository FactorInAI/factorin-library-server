import { Controller } from "@hotwired/stimulus"
import { request, ACCEPT_JSON } from "factorin_library/fetch_request"

// Controls a content item options dropdown.
//
// Handles:
//  - Open/close toggle with click-outside and Escape dismissal
//  - Selecting an option and PATCHing its payload to the server
//  - Closing the panel after its copy row has copied (the copy itself
//    is clipboard_controller's: one behavior for every copy affordance)
//
// Values:
//   url      [String] – the PATCH endpoint for updating the item
//
// Each selectable option carries:
//   data-option-key – its key
//   data-payload    – JSON string sent verbatim as the PATCH body
export default class extends Controller {
  static targets = ["trigger", "label", "options"]
  static values  = { url: String }

  connect() {
    this._boundClose = this.close.bind(this)
    this._boundKeydown = this._onKeydown.bind(this)
  }

  disconnect() {
    document.removeEventListener("click", this._boundClose)
    document.removeEventListener("keydown", this._boundKeydown)
  }

  toggle(event) {
    event.stopPropagation()
    if (this.optionsTarget.classList.contains("hidden")) {
      this._open()
    } else {
      this._close()
    }
  }

  close(event) {
    if (!this.element.contains(event.target)) {
      this._close()
    }
  }

  // For a row that acts in place, like Print, and leaves nothing to show.
  dismiss() {
    this._close()
  }

  async select(event) {
    const { payload } = event.currentTarget.dataset

    // Close dropdown immediately for responsiveness
    this._close()
    this.triggerTarget.disabled = true

    try {
      // JSON first, because that is what this code reads: the success path
      // below does response.json(). Rails negotiates on Accept order, so
      // listing the stream first would ask for the one shape this cannot parse.
      // The stream is still accepted as the fallback for a blocked change
      // refused by the host, which prepends a toast instead.
      const response = await request(this.urlValue, {
        method: "PATCH",
        accept: `${ACCEPT_JSON}, text/vnd.turbo-stream.html`,
        json: payload
      })

      if (response.ok) {
        const { url } = await response.json()
        Turbo.visit(url)
      } else {
        const contentType = response.headers.get("content-type") || ""
        if (contentType.includes("turbo-stream")) {
          Turbo.renderStreamMessage(await response.text())
        } else {
          console.error("Failed to update content item:", response.status)
        }
        this.triggerTarget.disabled = false
      }
    } catch (error) {
      console.error("Error updating content item:", error)
      this.triggerTarget.disabled = false
    }
  }

  // A copy row stays open long enough to show clipboard_controller's "Copied",
  // then the panel goes away — slightly before the label reverts, so the
  // fade-out still reads "Copied".
  closeAfterCopy() {
    clearTimeout(this._closeTimer)
    this._closeTimer = setTimeout(() => this._close(), 1400)
  }

  _open() {
    this.optionsTarget.classList.remove("hidden")
    this.triggerTarget.setAttribute("aria-expanded", "true")
    requestAnimationFrame(() => {
      this.optionsTarget.classList.add("transition", "ease-out", "duration-100", "opacity-100", "scale-100")
      this.optionsTarget.classList.remove("opacity-0", "scale-95")
    })
    document.addEventListener("click", this._boundClose)
    document.addEventListener("keydown", this._boundKeydown)
  }

  _close() {
    this.optionsTarget.classList.add("opacity-0", "scale-95")
    this.optionsTarget.classList.remove("opacity-100", "scale-100")
    setTimeout(() => {
      this.optionsTarget.classList.add("hidden")
      this.optionsTarget.classList.remove("transition", "ease-out", "duration-100")
    }, 100)
    this.triggerTarget.setAttribute("aria-expanded", "false")
    document.removeEventListener("click", this._boundClose)
    document.removeEventListener("keydown", this._boundKeydown)
  }

  _onKeydown(event) {
    if (event.key === "Escape") this._close()
  }
}
