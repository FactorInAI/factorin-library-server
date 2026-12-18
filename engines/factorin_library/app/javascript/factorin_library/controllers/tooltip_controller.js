import { Controller } from "@hotwired/stimulus"
import { computePosition, autoUpdate, flip, shift, offset, arrow } from "@floating-ui/dom"

// A tooltip for its element: shown on hover and focus, hidden on leave, blur
// and click, and kept beside the element by Floating UI.
//
//   <span data-controller="tooltip"
//         data-tooltip-content-value="Skills attached when this prompt is used."
//         data-tooltip-placement-value="top-start">?</span>
//
// Values:
//   content     – the tooltip's text, read once at connect
//   placement   – a Floating UI placement (default "top")
//   offset      – the gap to the element, in pixels (default 6)
//   allowHtml   – treat content as markup; for text an author wrote, never a
//                 person's input (default false)
//   customClass – one more class on the tooltip, e.g. "tooltip-constrained"
//
// The tooltip is a <div class="tooltip"> with an arrow, appended to <body>
// and drawn by the .tooltip styles; `open` shows it.
export default class extends Controller {
  static values = {
    content: { type: String, default: "" },
    placement: { type: String, default: "top" },
    offset: { type: Number, default: 6 },
    allowHtml: { type: Boolean, default: false },
    customClass: { type: String, default: "" }
  }

  connect() {
    this.tooltip = this.buildTooltip()
    document.body.appendChild(this.tooltip)

    this.cleanupAutoUpdate = autoUpdate(this.element, this.tooltip, () => this.updatePosition())

    this.show = () => this.showTooltip()
    this.hide = () => this.hideTooltip()
    this.listeners = [
      ["mouseenter", this.show],
      ["mouseleave", this.hide],
      ["focus", this.show],
      ["blur", this.hide],
      ["click", this.hide]
    ]
    this.listeners.forEach(([type, listener]) => this.element.addEventListener(type, listener))
  }

  disconnect() {
    this.listeners?.forEach(([type, listener]) => this.element.removeEventListener(type, listener))
    this.listeners = null
    this.cleanupAutoUpdate?.()
    this.cleanupAutoUpdate = null
    this.tooltip?.remove()
    this.tooltip = null
  }

  showTooltip() {
    if (!this.tooltip) return
    this.tooltip.classList.add("open")
    this.updatePosition()
  }

  hideTooltip() {
    this.tooltip?.classList.remove("open")
  }

  updatePosition() {
    const tooltip = this.tooltip
    if (!tooltip) return

    computePosition(this.element, tooltip, {
      placement: this.placementValue,
      middleware: [
        flip(),
        shift({ mainAxis: true, crossAxis: true, padding: 2 }),
        offset(this.offsetValue),
        arrow({ element: this.arrowElement })
      ]
    }).then(({ x, y, placement, middlewareData }) => {
      Object.assign(tooltip.style, { left: `${x}px`, top: `${y}px` })

      const side = placement.split("-")[0]
      const staticSide = { top: "bottom", right: "left", bottom: "top", left: "right" }[side]

      if (middlewareData.arrow) {
        const { x: arrowX, y: arrowY } = middlewareData.arrow
        Object.assign(this.arrowElement.style, {
          left: arrowX != null ? `${arrowX}px` : "",
          top: arrowY != null ? `${arrowY}px` : "",
          right: "",
          bottom: "",
          [staticSide]: "-4px"
        })
      }
    })
  }

  // private

  buildTooltip() {
    const tooltip = document.createElement("div")
    tooltip.classList.add("tooltip")
    if (this.customClassValue) tooltip.classList.add(this.customClassValue)
    tooltip.dataset.tooltipTarget = "content"

    if (this.allowHtmlValue) {
      tooltip.innerHTML = this.contentValue
    } else {
      tooltip.textContent = this.contentValue
    }

    this.arrowElement = document.createElement("div")
    this.arrowElement.classList.add("arrow")
    tooltip.appendChild(this.arrowElement)

    return tooltip
  }
}
