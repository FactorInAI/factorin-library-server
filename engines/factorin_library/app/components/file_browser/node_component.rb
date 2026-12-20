# frozen_string_literal: true

module FileBrowser
  # One row of a tree, and the rows under it: a folder with its caret, or a
  # file with its icon, each with its badges, its menu and what it accepts on
  # a drop. It draws whatever tree hands it the node (file_browser/README.md
  # has the node's keys), and it never asks what kind of row it is: its
  # paths, its links and its menu come from the resolver the tree hands it
  # (LibraryNodeResolver for the library's tree).
  #
  # What a host adds to a row travels in the node, because a row is drawn
  # recursively and in bulk: `badges` (each {label:, tone:}, a
  # Ui::KindBadgeComponent's), `trailing` (a component or HTML after the
  # name) and `row_classes` (on the row's own element). The library's tree
  # gets its badges from the :library_folder_tree_builder hook; a host's own
  # tree sets all three as their caller.
  class NodeComponent < FactorinLibrary::Component
    def initialize(
      node:,
      resolver:,
      draggable: false,
      context_menu_enabled: false,
      link_target_frame: nil,
      navigate_frame: nil,
      initially_visible: true,
      key_path: []
    )
      @node = node
      @resolver = resolver
      @draggable = draggable
      @context_menu_enabled = context_menu_enabled
      @link_target_frame = link_target_frame
      @navigate_frame = navigate_frame
      @initially_visible = initially_visible
      @key_path = key_path
    end

    attr_reader :node, :resolver, :draggable, :context_menu_enabled,
      :link_target_frame, :navigate_frame, :initially_visible, :key_path

    # Stable identifier for this folder, used to persist its open/closed state in
    # localStorage (see sidebar_nav_controller). Built from the raw node names along
    # the path from the tree root, so it survives re-renders. Only meaningful for
    # folder nodes.
    def folder_key
      (key_path + [node_name]).join("/")
    end

    # Key path handed to child nodes: this node's path plus its own raw name.
    def child_key_path
      key_path + [node_name]
    end

    # Whether this folder's children are visible on initial render.
    # Both this node must be visible AND this folder must be open.
    def child_initially_visible
      initially_visible && should_open?
    end

    def folder?
      node[:type] == :folder
    end

    # Classes a tree puts on the row's own element, where it marks the row
    # as a whole.
    def row_classes = node[:row_classes]

    # What a tree draws after the row's name and badges: a component, or
    # HTML.
    def trailing = node[:trailing]

    # The badges a tree adds after the kind's own: [{label:, tone:}].
    def badges = Array(node[:badges])

    # What the viewer may not do to the files directly in this folder, and
    # why ({write:, delete:}, each a reason): a file's row is the same for
    # every viewer, so its folder answers for it. A file menu's item that
    # `requires` one is disabled with its reason (context_menu#createMenu).
    def file_refusals = node[:file_refusals] || {}

    def has_path?
      node[:path].present?
    end

    def has_children?
      node[:children]&.any?
    end

    def has_add_action?
      node[:add_action].present?
    end

    def should_open?
      node[:open_by_default] != false
    end

    # The tree's own root: it never collapses, and its name links to its
    # page. The tree that builds the node says so.
    def is_root? = !!node[:root]

    # The root of a library with nothing in it, where the viewer may add files
    # (upload_into is "" for the root).
    def empty_root_upload? = is_root? && !has_children? && node[:upload_into] == ""

    # The root's box is the library root's drop zone, and the tree's padding
    # is its own, so the zone reaches the column's edges. It draws the shape
    # every drop zone has (Ui::DropZoneComponent's): a dashed line at rest in
    # an empty library, and otherwise only while a drag lights it.
    def root_zone_classes
      classes = "file-browser-root-zone flex-1 flex flex-col p-2"
      empty_root_upload? ? "#{classes} drop-target-standing" : classes
    end

    # Whether this file's current content was written for somebody and nobody
    # has said yes to it, from ContentItem#ai_status, denormalized so the tree
    # never joins content_versions to draw a row.
    def ai_status
      node[:object]&.ai_status if content_item_node?
    end

    # What the row draws for this file, decided once in
    # ContentItems::IconComponent and shared with the path bar so a file looks
    # the same in the tree as it does on its own page. The index row goes with
    # it, which is what a host reads to mark the file.
    def icon
      ContentItems::IconComponent.new(
        filename: node_name, kind: content_kind, item: (node[:object] if content_item_node?),
        ai_status: ai_status, mono: skill_file?
      )
    end

    # A file inside a skill. It has no ContentItem kind of its own, so the icon
    # would otherwise fall through to the extension hue, which is the answer
    # for a file from outside the library. SKILL.md included, for the same
    # reason it wears no blue page.
    def skill_file? = node.dig(:ref, :kind) == "skill_file"

    # The ContentItem kind behind this node, or nil for a node that has none.
    # The tree's own kinds are broader than ContentItem::KINDS ("skill_file",
    # and whatever a host's tree draws) and those have no icon of their own.
    #
    # SKILL.md included. The note's blue page would make the manifest look like
    # the skill in a list of the skill's own files; the blue belongs to the
    # folder, whose chevron carries it, because the folder is what the skill
    # is.
    def content_kind
      kind = node.dig(:ref, :kind)
      ContentItem::KINDS.include?(kind) ? kind : nil
    end

    # True for nodes that stand for a content item: every kind, an attachment
    # included, whose index row the icon is handed.
    def content_item_node?
      node[:object].present? && ContentItem::KINDS.include?(node.dig(:ref, :kind))
    end

    # Canonical DOM id for any content-item node, keyed on ContentItem.id so
    # that the broadcaster (LibraryTreeBroadcaster) and the tree produce the
    # same target string.
    def self.dom_id_for(content_item)
      "file_browser_node_#{content_item.id}"
    end

    # The word beside a filename that says what this file is. A note needs
    # none — a markdown file is a note unless it says otherwise — and a word
    # beats a glyph for the two that do, because it is read rather than
    # learned, and it leaves the file looking like a file.
    def kind_badge
      return I18n.t("factorin_library.file_browser.skill_badge") if skill_folder?

      ContentItem.badge_for(node.dig(:ref, :kind))
    end

    # A skill is a folder and keeps a folder's disclosure chevron; what marks it
    # is the badge after its name.
    def skill_folder? = node.dig(:ref, :kind) == "skill"

    # Said once, on the folder that is the mirror: what an edit under it does.
    # "Read-only" where nothing can be changed here, the word every surface
    # uses for it (Ui::StatusBadgeComponent :read_only); "GitHub" where a
    # change is saved to the repository, which is where an edit goes. Gray
    # rather than blue because it answers a different question from the kind
    # badge beside it: "Skill" is what the folder is. The two sit together on
    # a single-skill repository, which is one folder being both.
    def mirror_badge
      return unless mirror_root?

      node[:mirror_written_back] ? I18n.t("factorin_library.file_browser.github_badge") : Ui::StatusBadgeComponent::LABELS[:read_only]
    end

    # True only for the mirror itself, not for what is under it — see
    # LibraryFolderTreeBuilder#folder_node. `read_only?` is the inherited one.
    def mirror_root? = !!node[:mirror_root]

    # DOM attributes
    def node_dom_id
      return nil unless node[:ref] && node[:object]

      kind = node.dig(:ref, :kind)
      return nil unless ContentItem::KINDS.include?(kind)

      obj = node[:object]
      item_id = node.dig(:ref, :content_item_id) ||
        (obj.respond_to?(:content_item_id) ? obj.content_item_id : obj.id)
      return nil unless item_id

      "file_browser_node_#{item_id}"
    end

    # Whether the row is closed to the viewer, as the tree draws it: true
    # under a mirror (MirrorReadOnly) and wherever their role does not write.
    # LibraryFolderTreeBuilder works it out once on the way down, so no node
    # asks the database.
    def read_only? = !!node[:read_only]

    def draggable?
      draggable_data.present?
    end

    def draggable_data
      return nil if read_only?
      # The folder a grant is on: what is in it moves, the row itself does not
      # (LibraryFolderTreeBuilder#folder_node).
      return nil if node[:moves] == false
      return nil unless draggable

      move_path = node_paths.move_path
      return nil unless move_path

      {
        content_item_id: node.dig(:ref, :content_item_id) || node.dig(:ref, :skill_id) || node.dig(:ref, :folder_id),
        content_item_type: node.dig(:ref, :kind),
        # data-directory-path on the dragged item is fetched (PATCH) on drop —
        # see `droppable_controller`. The drop target supplies folder_id.
        directory_path: move_path
      }
    end

    # Every node in the tree carries a menu handler, even when it has no items:
    # right-clicking a node that offers nothing has to *stop* there, or the
    # event reaches an ancestor and opens a menu belonging to another folder.
    # The controller suppresses an empty one (see context_menu#showMenu).
    # A passage — a folder drawn only to reach a readable one — has no menu at
    # all: nothing on it is the viewer's to do, and a menu of disabled rows
    # would explain a folder they were never offered.
    def context_menu_data
      return nil unless context_menu_enabled
      return nil if node[:passage]

      build_context_menu_items
    end

    def droppable?
      droppable_data.present?
    end

    # The Stimulus controllers on the children area — the element that is both
    # a folder's drop zone and, below the root, the click target that toggles
    # it open.
    #
    # The root keeps the drop zone and loses the toggle, because it never
    # collapses. Losing `droppable` would cost more than a drop target:
    # SortableJS only lifts a row that is inside one of its own containers, so
    # with no Sortable over the root's children, nothing sitting at the top of
    # the library could be dragged at all.
    def children_area_controllers
      [("file-browser" unless is_root?), ("droppable" if droppable_data)].compact.join(" ")
    end

    # The builder's answer where it gave one (a folder), else the row's own:
    # a file or a skill file accepts nothing anyway. Not `||`: a mirror root
    # is not read-only and still takes nothing. Nil is "unsaid", not "no": the
    # tree rebuilds a folder key by key (LibraryTreeComponent#decorate), so a
    # folder the builder gave no answer arrives with the key present and nil,
    # and `fetch` would take that as an answer.
    def accepts_children?
      answer = node[:accepts_children]
      answer.nil? ? !read_only? : answer
    end

    def droppable_data
      return nil unless accepts_children?
      return nil unless folder? && node[:droppable_config]

      node[:droppable_config]
    end

    # What this row's menu offers, decided by the node's family through the
    # resolver (NodeMenu). The component says which node and what it may
    # accept; the menu says what to put on it.
    def build_context_menu_items
      resolver.menu_for(node,
        paths: node_paths,
        links: node_links,
        link_target_frame: link_target_frame,
        navigate_frame: navigate_frame,
        accepts_children: accepts_children?).items
    end

    # Every URL a row's actions post to comes from here, picked once by the
    # resolver (NodePaths). The component decides what the menu offers; the
    # paths object decides where each item goes.
    def node_paths
      @node_paths ||= resolver.paths_for(node)
    end

    # Every string a row copies to the clipboard comes from here, the same
    # way (NodeLinks): the two link forms for library rows, the bare path for
    # a skill's files.
    def node_links
      @node_links ||= resolver.links_for(node, label: display_label)
    end

    # Styling methods
    # Classes that express decisions go in Ruby.
    # Classes that express structure go in the template.
    # If removing this class would change the design system, it belongs in Ruby.
    # If removing it would just break the layout, it belongs in ERB.
    # But this is just a helper:
    def link_classes
      "cursor-pointer flex items-center py-0.5 text-body-md font-medium text-foreground w-full overflow-hidden no-underline"
    end

    # Content helpers
    def node_name
      node[:name].to_s
    end

    # User-facing label. Folders are real rows: name and display_name are the
    # same string. Falls back to `name` for nodes built outside
    # LibraryFolderTreeBuilder (a host's own tree, or a test's).
    # Obsidian shows a note as its name without .md, and so does this. The
    # extension is the app's business — ContentItem guarantees exactly one —
    # so it is not something to read in a file list either.
    #
    # Only the kinds whose extension is a foregone conclusion lose it. An
    # attachment keeps its own, because for an attachment the extension is the
    # point, and so does a skill's SKILL.md, which is a filename people know.
    def display_label
      label = (node[:display_name].presence || node[:name]).to_s
      return label unless HIDES_MARKDOWN_EXTENSION.include?(node.dig(:ref, :kind))

      label.sub(/\.md\z/, "")
    end

    # note and prompt: both are markdown by definition.
    HIDES_MARKDOWN_EXTENSION = %w[note prompt].freeze

    # The caret, on every folder. Every folder's name is a link, so an arrow
    # for "this links somewhere" would be on all of them, replacing the one
    # control that says "there is more inside" with one that says nothing.
    #
    # One glyph for every caret, turned rather than swapped: a closed folder's
    # is the open one's caret-down turned a quarter. The glyph is square, so
    # turning it leaves its point where the indent rule below it hangs (the
    # template's opening comment has the sum). These are the classes of the
    # caret's box; the glyph fills it.
    def folder_icon
      return "size-3 ms-0.5 me-1.5" if is_root?

      "size-3 ms-0.5 me-1.5 -rotate-90 transition-transform duration-200 ease-in-out " \
        "[.file-browser-folder-row:has(+details[open])_&]:rotate-0"
    end

    # A skill folder's chevron is blue — the same blue PAGE gives every content
    # item's icon. A skill is a folder that is also a thing you open and run,
    # and with the badge alone carrying that, the row would read as an ordinary
    # folder until your eye reached the end of the name.
    def folder_icon_classes
      skill_folder? ? "text-info" : "text-disabled-foreground"
    end

    def child_count
      return 0 unless has_children?

      node[:children].size
    end

    def should_show_child_count?
      return false if ["library", "skill"].include?(node.dig(:ref, :kind))

      !folder? || node[:path].blank?
    end
  end
end
