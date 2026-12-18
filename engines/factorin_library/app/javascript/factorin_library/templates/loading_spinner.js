import { iconSVG } from "factorin_library/icons"

// Shared loading spinner HTML for Stimulus controllers.
// Pass an optional inline style string to override height when the containing
// element has no height context (e.g. inside a flex-col with no defined height).
// Pass an optional label string to show descriptive text beside the spinner.
//
// The spinner is Phosphor's circle-notch, inlined (factorin_library/icons) so
// it takes currentColor from the page, turned by Tailwind's animate-spin.
const SPINNER = iconSVG("circle-notch", "inline-block size-8 animate-spin text-disabled-foreground")

export function loadingSpinnerHTML(style = '', label = '') {
  const labelHtml = label ? `<span class="ml-3 text-body-md">${label}</span>` : ''
  return `<div class="flex flex-1 items-center justify-center h-full w-full bg-background"${style ? ` style="${style}"` : ''}>
    ${SPINNER}${labelHtml}
  </div>`
}
