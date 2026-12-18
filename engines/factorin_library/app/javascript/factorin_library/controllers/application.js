// The one Stimulus application on the page, started on import.
//
//   import { application } from "factorin_library/controllers/application"
//   application.register("example", ExampleController)
//
// The engine registers its controllers here, and a host re-exports this same
// instance as its own (controllers/application), so both register into one
// place. It is window.Stimulus as well, the conventional handle for debugging
// from the console.
import { Application } from "@hotwired/stimulus"

const application = Application.start()

application.debug = false
window.Stimulus = application

export { application }
