// The library engine's JavaScript entry, pinned as "factorin_library". A host
// imports it ahead of its own controllers:
//
//   import "factorin_library"
//   import "controllers"
//
// Turbo first, since the stream actions register on the Turbo it puts on
// window; then the stream actions; then the one Stimulus application with the
// engine's controllers already registered in it.
import "@hotwired/turbo-rails"
import "factorin_library/turbo_streams"
import "factorin_library/controllers"
