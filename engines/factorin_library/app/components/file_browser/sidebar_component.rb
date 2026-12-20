# frozen_string_literal: true

module FileBrowser
  # A column beside a page: on a desk it collapses to a strip and is resized
  # by dragging its inner edge, and on a phone it opens over the page as a
  # drawer. Its body is drawn once, and on a phone the drawer borrows it
  # (sidebar_toggle_controller), so a tree in it is one tree, with one set of
  # ids and one stream.
  #
  # It knows nothing of what it holds: the library's tree is put in it by
  # FileBrowser::ShellComponent, on the left, and a page may stand a column of
  # its own on the right (`side: :end`); a host may put any navigation of its
  # own in either.
  #
  # Rendered inside an element carrying the `sidebar-toggle` controller,
  # which owns collapsing, resizing and the drawer, with the same side.
  #
  # side:  :start (left, the default) or :end (right)
  # icon:  the glyph on its toggle and on the phone's strip
  # label: the name of what it holds, for its title and buttons; nil for the
  #        library's tree
  class SidebarComponent < FactorinLibrary::Component
    renders_one :body

    SIDES = %i[start end].freeze

    def initialize(closeable: true, default_closed: false, side: :start, icon: :list, label: nil)
      raise ArgumentError, "side must be one of #{SIDES}" unless SIDES.include?(side)

      @closeable = closeable
      @default_closed = default_closed
      @side = side
      @icon = icon
      @label = label
    end

    attr_reader :closeable, :default_closed, :icon

    def end? = @side == :end

    def toggle_label = @label ? t("factorin_library.file_browser.sidebar.toggle_named", name: @label) : t("factorin_library.file_browser.sidebar.toggle")

    def title = @label || t("factorin_library.file_browser.sidebar.title")

    def open_label = @label ? t("factorin_library.file_browser.sidebar.open_named", name: @label) : t("factorin_library.file_browser.sidebar.open")

    def aside_classes
      class_names(
        closeable ? "hidden md:flex md:w-1/4" : "flex",
        "group relative flex-col bg-card border-border transition-[width] duration-300 ease-in-out overflow-hidden w-1/3 min-w-8 min-h-0",
        end? ? "border-s" : "border-e",
        (closeable && default_closed) ? "collapsed" : "expanded"
      )
    end
  end
end
