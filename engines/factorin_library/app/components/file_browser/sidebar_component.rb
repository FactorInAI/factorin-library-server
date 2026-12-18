# frozen_string_literal: true

module FileBrowser
  # The column a page's navigation sits in: beside the page on a desk, where
  # it collapses to a strip and is resized by dragging its edge, and over the
  # page on a phone, where it opens as a drawer. Its body is drawn once, and
  # on a phone the drawer borrows it (sidebar_toggle_controller), so a tree in
  # it is one tree, with one set of ids and one stream.
  #
  # It knows nothing of what it holds: the library's tree is put in it by
  # FileBrowser::ShellComponent, which mounts the tree's own controller
  # around it, and a host may put any navigation of its own in it.
  #
  # Rendered inside an element carrying the `sidebar-toggle` controller,
  # which owns collapsing, resizing and the drawer.
  class SidebarComponent < FactorinLibrary::Component
    renders_one :body

    def initialize(closeable: true, default_closed: false)
      @closeable = closeable
      @default_closed = default_closed
    end

    attr_reader :closeable, :default_closed
  end
end
