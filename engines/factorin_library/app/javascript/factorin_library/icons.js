// Phosphor glyphs for markup built in JavaScript, each in the weight
// Ui::IconComponent draws it in (vendor/phosphor/GLYPHS).
//
// Server-rendered markup draws icons with Ui::IconComponent; a script that
// builds DOM at runtime (a context menu row, a loading spinner) cannot render
// a component, so the few glyphs it needs are inlined here as path data and
// drawn by iconSVG. Every glyph is on Phosphor's 256 x 256 grid and filled
// with currentColor, so it takes the text color of wherever it sits.
//
//   import { iconSVG } from "factorin_library/icons"
//   element.innerHTML = iconSVG("copy", "size-4 text-muted-foreground")

export const ICON_PATHS = {
  copy: "M216,32H88a8,8,0,0,0-8,8V80H40a8,8,0,0,0-8,8V216a8,8,0,0,0,8,8H168a8,8,0,0,0,8-8V176h40a8,8,0,0,0,8-8V40A8,8,0,0,0,216,32ZM160,208H48V96H160Zm48-48H176V88a8,8,0,0,0-8-8H96V48H208Z",
  check: "M229.66,77.66l-128,128a8,8,0,0,1-11.32,0l-56-56a8,8,0,0,1,11.32-11.32L96,188.69,218.34,66.34a8,8,0,0,1,11.32,11.32Z",
  "circle-notch": "M232,128a104,104,0,0,1-208,0c0-41,23.81-78.36,60.66-95.27a8,8,0,0,1,6.68,14.54C60.15,61.59,40,93.27,40,128a88,88,0,0,0,176,0c0-34.73-20.15-66.41-51.34-80.73a8,8,0,0,1,6.68-14.54C208.19,49.64,232,87,232,128Z"
}

// The <svg> markup for one glyph, decorative (aria-hidden), with the given
// classes. An unknown name draws nothing.
export function iconSVG(name, className = "") {
  const path = ICON_PATHS[name]
  if (!path) return ""

  const classAttribute = className ? ` class="${className}"` : ""
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" fill="currentColor" aria-hidden="true" focusable="false"${classAttribute}><path d="${path}"/></svg>`
}

// The two icons a copy trigger swaps between, as the clipboard controller
// finds them: a copy glyph shown at rest and a check mark shown once the copy
// has landed, in the success color. Append both to a trigger built at runtime.
//
//   size:      the glyphs' size utility.
//   idleColor: the copy glyph's color utility.
export function clipboardIconElements({ size = "size-4", idleColor = "text-muted-foreground" } = {}) {
  // No display utility on either span: the controller shows and hides them
  // with `hidden` alone, which nothing else on the span competes with.
  const idle = document.createElement("span")
  idle.dataset.clipboardIcon = "idle"
  idle.innerHTML = iconSVG("copy", `${size} ${idleColor}`)

  const copied = document.createElement("span")
  copied.className = "hidden"
  copied.dataset.clipboardIcon = "copied"
  copied.innerHTML = iconSVG("check", `${size} text-success`)

  return [idle, copied]
}
