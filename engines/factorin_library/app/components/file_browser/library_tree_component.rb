# frozen_string_literal: true

module FileBrowser
  # The library's tree: every folder, skill and file the viewer reaches, as
  # LibraryFolderTreeBuilder builds it, each row drawn by NodeComponent with
  # the library's resolver (LibraryNodeResolver) for its paths, links and
  # menu. Where each row links, what its folder can start and what it takes
  # on a drop are worked out here, once, on the way down.
  #
  # A host adds to it in two ways. Its badges on a row are the node's
  # (`badges`, set by the :library_folder_tree_builder hook). What the
  # library's own row can start besides content, it answers through
  # #root_actions, a hook method (:file_browser_library_tree_component),
  # reading #library and #user.
  class LibraryTreeComponent < FactorinLibrary::Component
    # The kinds a person can start from a folder. What each is *called* comes
    # from ContentItem.kind_label, which reads the locale, so the menu says
    # "New Note" without the kind itself being renamed, and a translation has
    # one place to set.
    #
    # Order is not set here: the menu also offers Folder and, at the library
    # root, whatever its host adds, and those come from elsewhere.
    # #new_item_actions_for sorts the assembled list so there is one rule
    # rather than three lists that have to agree.
    NEW_CONTENT_KINDS = %w[attachment note prompt skill].freeze

    # Every type a folder accepts on drop, as the space-separated list
    # droppable_controller matches the dragged item's type against. Folders are
    # rows like the rest, so a folder drags into a folder the same way a note does.
    #
    # Read off ContentKind rather than written out, because a kind left out of
    # this string is a row that lifts and that nothing will take: the drag
    # starts, the ghost follows the cursor and no zone ever lights. Everything a folder holds belongs here (the three
    # content kinds, a skill and a folder) and a fourth kind needs no edit.
    DROP_ACCEPT_TYPES = (ContentKind::NAMES + %w[skill folder]).join(" ").freeze

    # @param library [Library] The library to draw
    # @param user [User, nil] Who is looking. VisibleLibrary narrows the tree
    #   to what they reach; with no viewer the whole library is drawn.
    # @param draggable [Boolean] Enable drag-and-drop
    # @param context_menu_enabled [Boolean] Enable right-click context menus
    # @param link_target_frame [String] Turbo Frame ID for file link navigation
    # @param navigate_frame [String, nil] Frame to navigate after a delete
    def initialize(
      library:,
      user: nil,
      draggable: true,
      context_menu_enabled: true,
      link_target_frame: nil,
      navigate_frame: nil
    )
      @library = library
      @user = user
      @draggable = draggable
      @context_menu_enabled = context_menu_enabled
      @link_target_frame = link_target_frame
      @navigate_frame = navigate_frame
    end

    attr_reader :library, :user, :link_target_frame, :navigate_frame

    # Dragging and the context menu are on for every member, whatever their
    # role: what a node offers is the node's own answer (`read_only`,
    # `accepts_children`, `deletes`), which LibraryFolderTreeBuilder works out
    # from the viewer's role and their grants.
    attr_reader :draggable

    attr_reader :context_menu_enabled

    def decorated_tree
      return @decorated_tree if defined?(@decorated_tree)

      @decorated_tree = if library&.persisted?
        decorate(LibraryFolderTreeBuilder.new(library: library, view: view).build).merge(root: true)
      end
    end

    # A node as this tree draws it: its links, what it can start and what it
    # takes on a drop, worked out here from what the builder said.
    def decorate(node)
      (node[:type] == :folder) ? decorate_folder(node) : decorate_file(node)
    end

    # How each row is resolved: the library's kinds.
    def resolver
      @resolver ||= LibraryNodeResolver.new(navigate_frame: navigate_frame)
    end

    # True when the viewer's tree is not narrowed: any member's but a custom
    # member's, or nobody's. It says what is drawn, not what is written.
    def whole_library? = view.nil? || view.whole?

    # The stream that keeps this tree current, nil for a narrowed tree. A
    # file's row is the same for every viewer (what they may do to it is its
    # folder's #file_refusals_for), so every whole tree takes the same rows.
    def live_stream
      LibraryTreeBroadcaster.stream_for(library) if library&.persisted? && whole_library?
    end

    # What the library's own row can start besides content and folders, a
    # host's to answer: each {label:, path:}, with `badge:` for a word beside
    # it and `full_page: true` for a page that is not drawn in the file's
    # frame. Asked only where the viewer may start something at the root.
    def root_actions = []

    private

    # What the viewer sees where (VisibleLibrary). nil, the whole library, when
    # nobody is named as looking.
    def view
      return @view if defined?(@view)
      @view = (VisibleLibrary.for(user, library) if user && library&.persisted?)
    end

    # Why a row is closed to the viewer, for the menu's disabled reason. The
    # builder marks a node `locked` where their role does not write: their
    # library role, with no grant on the way down that does: a custom member
    # was given it to read (:shared), and anyone else has a read-only role in
    # the library (:role). Otherwise it is a mirror (nil). Asked of a folder
    # that takes no children as well as of a read-only row: a locked library
    # root is both, and a mirror's own root is only the first.
    def read_only_reason_for(node)
      return nil unless node[:locked]
      whole_library? ? :role : :shared
    end

    # Whether the viewer's role reaches Delete on this row (archive is
    # destructive): an Editor edits rows and does not remove them. The library
    # tree answers per node, because a grant can raise the role on one folder
    # (LibraryFolderTreeBuilder::Standing); a node with no such answer asks
    # the library role.
    def role_deletes_for(node)
      node[:deletes].nil? ? role_deletes? : node[:deletes]
    end

    def role_deletes?
      return @role_deletes if defined?(@role_deletes)
      @role_deletes = view.nil? || !!view.role&.permits?(:archive)
    end

    # A library closed to writes starts nothing anywhere in the tree.
    def tree_read_only?
      return @tree_read_only if defined?(@tree_read_only)
      @tree_read_only = !!library&.read_only?
    end

    # In a narrowed tree (a custom member's) a node that takes no children
    # offers no way to start one. In a whole tree a mirror, and a folder a
    # read-only role cannot write in, keep their grayed entries, which say
    # why; a custom member was never going to write outside what a grant
    # opens to them and needs no explanation on every folder.
    def starts_nothing?(node)
      tree_read_only? || node[:passage] || (!whole_library? && !node[:accepts_children])
    end

    def library_slug = library&.slug

    def decorate_folder(node)
      # Decorate children first so parents can inspect child paths (bottom-up)
      children = (node[:children] || []).map { |child| decorate(child) }

      # Rebuilt key by key rather than merged, so anything the builder sets
      # and this list forgets is dropped silently: a key a folder's menu reads
      # (read_only, say) has to be listed here.
      {
        type: :folder,
        name: node[:name],
        display_name: node[:display_name],
        full_path: node[:full_path],
        object: node[:object],
        ref: node[:ref],
        passage: node[:passage],
        read_only: node[:read_only],
        moves: node[:moves],
        accepts_children: node[:accepts_children],
        read_only_reason: read_only_reason_for(node),
        role_deletes: role_deletes_for(node),
        mirror_root: node[:mirror_root],
        mirror_written_back: node[:mirror_written_back],
        file_refusals: file_refusals_for(node),
        upload_into: upload_into_for(node),
        badges: node[:badges],
        # A passage has no page for this viewer: its name is the whole of it.
        path: (folder_path_for(node) unless node[:passage]),
        item_path: (item_path_for(node) unless node[:passage]),
        open_by_default: open_by_default?(node),
        add_action: add_action_for(node),
        new_item_actions: new_item_actions_for(node),
        droppable_config: droppable_config_for(node),
        children: children
      }
    end

    # What the viewer may not do to the files directly in this folder, and
    # why: {write:, delete:}, each a NodeMenu reason, absent where they may.
    # Said once, on the folder, from the standing the builder gives its files
    # (`files`), so a file's own row says nothing about who is looking.
    def file_refusals_for(node)
      files = node[:files] or return {}
      reason = read_only_reason_for(files)
      {
        write: NodeMenu.write_refusal(read_only: files[:read_only], reason: reason),
        delete: NodeMenu.delete_refusal(read_only: files[:read_only], reason: reason,
          role_deletes: role_deletes_for(files))
      }.compact
    end

    # Every file in the tree is linked the same way, because every file has
    # the same shape of address: the library slug plus its own path. A file's
    # node is the same for every viewer (#file_refusals_for).
    def decorate_file(node)
      slug = node.dig(:ref, :library_slug) || library_slug

      case node.dig(:ref, :kind)
      when *ContentItem::KINDS
        node.merge(path: LibraryPathBuilder.page_path(node[:object].path, library: slug))
      when "skill_file"
        node.merge(path: LibraryPathBuilder.page_path(
          File.join(node.dig(:ref, :skill_path).to_s, node[:full_path] || node[:name]), library: slug
        ))
      else
        node
      end
    end

    # Where a folder's name goes when you click it. Every folder in the library
    # has a page at its own path, where its license and what is staged against
    # it live, so the row links to it, and the caret beside it is what opens
    # the folder in place.
    def folder_path_for(node)
      return nil unless library_slug

      case node.dig(:ref, :kind)
      when "library" then "/#{library_slug}"
      when "folder" then LibraryPathBuilder.page_path(node.dig(:ref, :path), library: library_slug)
      when "skill" then LibraryPathBuilder.page_path(node.dig(:ref, :skill_path), library: library_slug)
      end
    end

    # The page a folder node has, for the sidebar's "you are here" mark.
    #
    # A file is found by its own link; a folder cannot be, because a folder's
    # path is a prefix of every path beneath it and would match before any of
    # them (see sidebar_nav_controller#_updateActive, which searches links only
    # within .file-browser-file for exactly that reason). So a folder announces
    # its page here instead: every folder, not only a skill.
    #
    # The library root is left out. It is not a row you select, and its path is
    # a prefix of everything.
    def item_path_for(node)
      return nil if node.dig(:ref, :kind) == "library"

      folder_path_for(node)
    end

    # The root always opens; SidebarNavController opens the rest as needed by
    # walking the DOM to the active file.
    def open_by_default?(node) = node.dig(:ref, :kind) == "library"

    # A skill, and a folder inside one, start a file in themselves.
    def add_action_for(node)
      return if starts_nothing?(node)

      label = I18n.t("factorin_library.file_browser.new_items.file")
      case node.dig(:ref, :kind)
      when "skill_folder"
        skill_path = node.dig(:ref, :skill_path)
        return nil unless skill_path && node.dig(:ref, :subscope) == "skill"

        directory = "#{node[:full_path].presence || node[:name]}/"
        {label: label, path: LibraryPathBuilder.page_path(skill_path, library: library_slug,
          mode: :new_file, directory: directory)}
      when "skill"
        {label: label, path: LibraryPathBuilder.page_path(node.dig(:ref, :skill_path),
          library: library_slug, mode: :new_file)}
      end
    end

    # Everything this folder can start, alphabetically. Every plain folder and
    # the library root hold all the content kinds, which land in the folder
    # via folder_id; the root adds whatever its host answers (#root_actions).
    #
    # Alphabetical because there is no better order and every other one has to
    # be remembered. The list is assembled from more than one source, so
    # sorting once at the end is the only way they cannot disagree.
    def new_item_actions_for(node)
      return [] if starts_nothing?(node)
      return [] unless node[:type] == :folder

      actions = []
      if (primary = add_action_for(node))
        actions << primary
      end
      actions.concat(root_actions) if node.dig(:ref, :kind) == "library"

      if content_home?(node)
        # A folder is a place, not a kind of content, so it is named here rather
        # than read out of ContentItem's kind labels; but it starts the same way
        # everything else does, from the folder you opened the menu on.
        actions << {label: I18n.t("factorin_library.file_browser.new_items.folder"), path: new_content_path("folder", node)}
        NEW_CONTENT_KINDS.each do |kind|
          actions << {label: ContentItem.kind_label(kind), path: new_content_path(kind, node)}
        end
      end

      actions.uniq { |action| action[:label] }.sort_by { |action| action[:label] }
    end

    # A folder that holds library content: the library root and any plain
    # folder. A skill's subtree holds files of its own instead.
    def content_home?(node)
      %w[library folder].include?(node.dig(:ref, :kind))
    end

    # The folder files dropped on this one from the desktop are uploaded
    # into ("" for the root), or nil where nothing may be added: a closed
    # library, a passage, a mirror. Every folder that takes files has one,
    # a skill's included, which takes no row moved in (#content_home?).
    def upload_into_for(node)
      return nil if tree_read_only? || node[:passage]
      return nil unless node.key?(:accepts_children) ? node[:accepts_children] : !node[:read_only]

      ref = node[:ref] || {}
      case ref[:kind]
      when "library" then ""
      when "folder" then ref[:folder_id].to_s
      when "skill" then ref[:skill_id].to_s
      when "skill_folder" then node[:folder_id].to_s
      end
    end

    # The "new X in this folder" link: one route, parameterized by the kind and
    # by the folder the node stands for (the library root passes no folder_id).
    # A folder is the exception, as ever: it keeps its own id-keyed route.
    def new_content_path(kind, node)
      folder_id = node.dig(:ref, :folder_id)
      return routes.library_new_folder_path(library_slug, folder_id: folder_id) if kind == "folder"

      routes.library_root_path(library_slug, mode: "new", kind: kind, folder_id: folder_id)
    end

    # The unified `droppable_controller` config:
    #   kind:    "directory"
    #   accept:  content-item types accepted, space-separated
    #   payload: request body posted by the controller on drop
    def droppable_config_for(node)
      return nil if node[:passage]
      return nil unless content_home?(node)

      {kind: "directory", accept: DROP_ACCEPT_TYPES, payload: {folder_id: node.dig(:ref, :folder_id)}}
    end

    def routes = Rails.application.routes.url_helpers

    ActiveSupport.run_load_hooks(:file_browser_library_tree_component, self)
  end
end
