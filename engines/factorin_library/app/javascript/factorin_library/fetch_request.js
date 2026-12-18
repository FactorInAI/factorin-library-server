import { navigateToFrame } from "factorin_library/turbo_streams"

// The only sanctioned way to call the server from Stimulus.
//
// Every request the app's JavaScript makes to its own server goes through
// `request` (or `fetchRequest`, built on it). It sets the three things a
// hand-rolled fetch is apt to forget one of: the CSRF token, an explicit `Accept`
// so Rails negotiates the right format, and same-origin credentials so the
// session cookie travels. A controller must not call bare `fetch(` — if it
// needs something this module lacks, extend the module.
//
// The one thing fetch cannot do is report upload progress, so
// upload_progress_controller drives its multipart uploads over XMLHttpRequest.
// It still takes its CSRF token from `csrfToken()` here.

export const ACCEPT_JSON = "application/json"
export const ACCEPT_TURBO_STREAM = "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"

export function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content || ""
}

// One request to the server. Returns the Response for the caller to read;
// nothing is thrown for a non-2xx status, only for a network failure.
//
//   method:  HTTP verb, default GET.
//   accept:  the Accept header, default turbo-stream (use ACCEPT_JSON for JSON
//            endpoints, or list several in preference order).
//   json:    an object (or already-serialized string) sent as the body with
//            Content-Type application/json.
//   body:    a FormData or string sent as-is; the browser sets the content type
//            (and the multipart boundary) itself.
//   headers: extra headers merged after the defaults.
//   signal:  an AbortSignal to cancel the request.
export function request(url, { method = "GET", accept = ACCEPT_TURBO_STREAM, json, body, headers = {}, signal } = {}) {
  const init = {
    method: method.toUpperCase(),
    credentials: "same-origin",
    headers: { "X-CSRF-Token": csrfToken(), "Accept": accept, ...headers },
    signal
  }

  if (json !== undefined) {
    init.headers["Content-Type"] = "application/json"
    init.body = typeof json === "string" ? json : JSON.stringify(json)
  } else if (body !== undefined) {
    init.body = body
  }

  return fetch(url, init)
}

// Render a turbo-stream response into the page. Returns the stream HTML that was
// rendered, or null if the response was not a turbo stream.
export async function renderStream(response) {
  const contentType = response.headers.get("content-type") || ""
  if (!contentType.includes("turbo-stream")) return null

  const html = await response.text()
  Turbo.renderStreamMessage(html)
  return html
}

// Sends a non-GET request with CSRF, then navigates or renders the turbo stream response.
// navigateTo: URL to visit after a successful response (skips renderStreamMessage).
// navigateFrame: ID of a turbo-frame to navigate to instead of doing a full Turbo.visit.
export async function fetchRequest(url, { method = 'DELETE', confirm: confirmMsg, navigateTo, navigateFrame } = {}) {
  if (confirmMsg && !window.confirm(confirmMsg)) return

  const response = await request(url, { method })

  // A refusal still has something to say. The server answers 422 with a toast
  // turbo-stream (respond_with_service_error), and returning early on any
  // non-2xx would throw that away, so a delete refused inside a git mirror
  // would look like a menu item that did nothing at all.
  if (!response.ok) {
    await renderStream(response)
    return
  }

  if (navigateTo) {
    if (navigateFrame) {
      navigateToFrame(navigateFrame, navigateTo)
    } else {
      Turbo.visit(navigateTo)
    }
  } else {
    const html = await response.text()
    Turbo.renderStreamMessage(html)
  }
}
