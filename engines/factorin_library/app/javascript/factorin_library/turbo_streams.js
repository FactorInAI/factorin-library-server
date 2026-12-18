// The library's custom Turbo stream actions, and the frame navigation they
// share with the controllers. Importing the module registers the actions and
// configures Turbo once; it must be imported after "@hotwired/turbo-rails",
// which puts `Turbo` on window.
//
//   <turbo-stream action="navigate_frame" target="main_content">
//     <template>/acme/notes/today.md</template>
//   </turbo-stream>
//
//   import { navigateToFrame } from "factorin_library/turbo_streams"
//   navigateToFrame("main_content", "/acme/notes/today.md")
//
// The actions:
//   navigate_frame – loads the URL in the template into the target frame, or
//                    visits it when the target is _top
//   update_meta    – sets the document title to the template's text
//   remove_later   – removes the targets after `after` milliseconds
//   reset_form     – resets the target forms
//   scroll_to      – scrolls the targets into view, smoothly
//   reload_frame   – reloads the target frames from their own src

// The session key under which a main-pane navigation records where the person
// was, for a link that goes back there (unsaved_text_controller reads it).
const NAVIGATION_ORIGIN_KEY = "factorin:navigationOriginUrl"

// How long a frame's reload waits for more requests to join it
// (reload_frame), and the frames with one waiting.
const RELOAD_COALESCE_MS = 300
const scheduledReloads = new WeakSet()

// The frame whose navigation the address bar follows.
const MAIN_FRAME_ID = "main_content"

// The state on a history entry the main pane pushed (navigateFrameElement).
const PANE_STATE = { factorinPane: true }

// A library file's URL ends in its own extension (/acme/files/haiku.txt), and
// Turbo refuses to visit a URL with an extension on its list: it would leave a
// form submission or a frame visit to the browser, which shows a stream
// response as plain text. Every URL here is a route that answers HTML or a
// stream, so the list is emptied, before any navigation.
Turbo.config.drive.unvisitableExtensions.clear()

// Navigate the frame with this id to a URL. See navigateFrameElement.
export function navigateToFrame(frameId, url) {
  navigateFrameElement(document.getElementById(frameId), url)
}

// Navigate a given frame element to a URL, for when the same frame id is on the
// page more than once (a browser shell on the page and another in a modal).
//
// It sets the frame's src rather than visiting with data-turbo-action, which
// would re-render the whole page and reconnect every Stimulus controller. The
// main pane also pushes the URL to history, so the address bar follows it,
// after recording where the person came from. Its history entries are its
// own (PANE_STATE), and Back or Forward onto one loads that page in the pane:
// Turbo restores only the entries it made.
export function navigateFrameElement(frame, url) {
  if (!frame) return

  if (frame.id === MAIN_FRAME_ID) {
    sessionStorage.setItem(NAVIGATION_ORIGIN_KEY, window.location.href)
    history.pushState(PANE_STATE, "", url)
    // A URL the server redirects (a link it resolves) ends somewhere else, and
    // the address bar says where.
    frame.addEventListener("turbo:frame-render", (event) => {
      const response = event.detail.fetchResponse
      if (response?.redirected) history.replaceState(PANE_STATE, "", response.location.href)
    }, { once: true })
  }

  frame.src = url
}

window.addEventListener("popstate", (event) => {
  if (!event.state?.factorinPane) return
  const frame = document.getElementById(MAIN_FRAME_ID)
  if (frame) frame.src = window.location.href
})

// The text of a stream's <template>, trimmed: the URL or title it carries,
// which needs no attribute escaping there.
function templateText(stream) {
  return (stream.templateContent.textContent || "").trim()
}

const actions = {
  // Keeps the frame element, and with it every data attribute Stimulus reads
  // on it, rather than replacing it.
  navigate_frame() {
    const url = templateText(this)
    if (!url) return

    const target = this.getAttribute("target")
    if (target === "_top") {
      Turbo.visit(url)
    } else {
      navigateToFrame(target, url)
    }
  },

  update_meta() {
    const title = templateText(this)
    if (title) document.title = title
  },

  remove_later() {
    const elements = this.targetElements
    setTimeout(() => {
      elements.forEach((element) => element.remove())
    }, this.getAttribute("after"))
  },

  reset_form() {
    this.targetElements.forEach((form) => form.reset())
  },

  scroll_to() {
    this.targetElements.forEach((element) => element.scrollIntoView({ behavior: "smooth" }))
  },

  // A <turbo-frame>'s own reload, which fetches its src with the subscriber's
  // own session. An element without one is skipped. Reloads coalesce: one
  // already scheduled for a frame takes every request that arrives before it
  // fires, so an agent making twenty files reloads a tree once, not twenty
  // times, and still after the last change it was told about.
  reload_frame() {
    this.targetElements.forEach((element) => {
      if (typeof element.reload !== "function" || scheduledReloads.has(element)) return

      scheduledReloads.add(element)
      setTimeout(() => {
        scheduledReloads.delete(element)
        if (element.isConnected) element.reload()
      }, RELOAD_COALESCE_MS)
    })
  }
}

Object.entries(actions).forEach(([name, action]) => {
  Turbo.StreamActions[name] = action
})
