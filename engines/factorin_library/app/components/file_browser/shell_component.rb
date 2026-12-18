# frozen_string_literal: true

module FileBrowser
  # The split pane every library page sits in: the sidebar on the left
  # (FileBrowser::SidebarComponent), holding the library's tree, and the page
  # on the right, in a frame of its own that the tree's links navigate.
  #
  # The tree is loaded into the sidebar as a lazy frame (FileBrowserController
  # #tree), so a page is never held up by it. A host composes the same two
  # panes around a tree of its own by filling `tree`, and says what the pane
  # shows before anything is picked by filling `placeholder`.
  #
  # library:            the library whose tree the sidebar draws
  # frame_id:           the page frame's id, which the tree's links target
  # frame_target:       the frame's `target`: what a link or form inside the
  #                     pane navigates when it names no frame itself. Nil is
  #                     the pane; "_top" makes the pane a plain container
  # initial_frame_src:  with nothing in `page`, the pane fetches this on load
  # closed:             whether the sidebar starts collapsed, a host's call
  #                     for its own pages
  # closeable:          false for a sidebar that is always open and never a
  #                     drawer
  # data:               data attributes for the shell's own element, by which
  #                     a host tells its shells apart
  class ShellComponent < FactorinLibrary::Component
    renders_one :page
    renders_one :tree
    renders_one :placeholder

    def initialize(library: nil, frame_id: "main_content", frame_target: nil, initial_frame_src: nil,
      closed: false, closeable: true, data: {})
      @library = library
      @frame_id = frame_id
      @frame_target = frame_target
      @initial_frame_src = initial_frame_src
      @closed = closed
      @closeable = closeable
      @data = data
    end

    attr_reader :library, :frame_id, :frame_target, :initial_frame_src, :closed, :closeable, :data
  end
end
