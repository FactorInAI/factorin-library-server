# frozen_string_literal: true

module FileBrowser
  # What a tree row's context menu offers, one small class per node family,
  # the same shape as NodePaths and NodeLinks beside it.
  #
  # The family is decided once, by the resolver of the tree that draws the
  # row (LibraryNodeResolver for the library's), and each class lists only
  # the items its own family has. A host's tree brings its own families on
  # this Base. Two rules hold across all of them, which is why they live in
  # Base rather than in each subclass:
  #
  #   A writing entry inside a mirror is DISABLED, not removed. Removing it
  #   would make the menu change shape depending on where you clicked, so the
  #   same folder would offer four items here and one there and nothing would
  #   say why. A grayed row
  #   with a reason answers the question a missing row raises: not "where did
  #   Delete go" but "why can I not delete this".
  #
  #   An item is nil without a path, and the caller compacts. A family that has
  #   no route for something simply gets nil from NodePaths and says nothing.
  module NodeMenu
    # Why the writing entries are disabled, shown on the item itself, read
    # from the locale (factorin_library.file_browser.refusals) when asked, so
    # each request reads its own locale.
    def self.disabled_in_mirror = I18n.t("factorin_library.file_browser.refusals.in_mirror")

    # The same grayed row for a custom member, where a grant lets them read
    # and not write.
    def self.disabled_when_shared = I18n.t("factorin_library.file_browser.refusals.shared")

    # And for a member whose role writes nothing here, or removes nothing.
    def self.disabled_for_role = I18n.t("factorin_library.file_browser.refusals.role")

    def self.disabled_delete_for_role = I18n.t("factorin_library.file_browser.refusals.role_delete")

    # Why a row may not be written, or nil where it may: read-only, and the
    # reason the tree gave (`read_only_reason`: :shared, :role, or a mirror).
    def self.write_refusal(read_only:, reason:)
      return nil unless read_only

      case reason
      when :shared then disabled_when_shared
      when :role then disabled_for_role
      else disabled_in_mirror
      end
    end

    # Why a row may not be deleted, or nil: what closes it to writes, else a
    # role that edits and does not remove (`role_deletes` false).
    def self.delete_refusal(read_only:, reason:, role_deletes:)
      write_refusal(read_only: read_only, reason: reason) ||
        (disabled_delete_for_role if role_deletes == false)
    end

    class Base
      attr_reader :node, :paths, :links, :link_target_frame, :navigate_frame, :accepts_children

      def initialize(node, paths:, links:, link_target_frame: nil, navigate_frame: nil, accepts_children: true)
        @node = node
        @paths = paths
        @links = links
        @link_target_frame = link_target_frame
        @navigate_frame = navigate_frame
        @accepts_children = accepts_children
      end

      def items = build.compact

      private

      # Each family says what it offers; nils are dropped by #items.
      def build = []

      def kind = node.dig(:ref, :kind)

      def name = node[:name]

      def read_only? = !!node[:read_only]

      def disabled_reason = NodeMenu.write_refusal(read_only: true, reason: node[:read_only_reason])

      # ── The items every family builds the same way ────────────────────────

      def new_file_item(path = paths.new_file_path)
        return nil unless path

        disable_unless_accepting({label: I18n.t("factorin_library.file_browser.menu.new_file"), path: path, method: "GET", target_frame: link_target_frame})
      end

      # Removing a mirror's own root is the person's to do, skill or not
      # (Folder#removable_locally?), so Delete stays live there even where the
      # row is otherwise read-only. A row a grant only lets the viewer read
      # and a read-only role are different reasons and keep the row disabled.
      # Last, the role on this row: an Editor edits rows and does not remove
      # them.
      def delete_item(path, confirm:, **navigation)
        return nil unless path

        item = {label: I18n.t("factorin_library.file_browser.menu.delete"), path: path, method: "DELETE", confirm: confirm, **navigation}
        removable_mirror_root = node[:mirror_root] && node[:read_only_reason].nil?
        refusal = NodeMenu.delete_refusal(read_only: read_only? && !removable_mirror_root,
          reason: node[:read_only_reason], role_deletes: node[:role_deletes])
        refusal ? item.merge(disabled: true, disabled_reason: refusal) : item
      end

      # A file's row is drawn the same for every viewer, so what they may do to
      # it is not on the row: the folder holding it says so
      # (LibraryTreeComponent's `file_refusals`), and the menu applies the
      # folder's reason to the item that `requires` it (context_menu#createMenu).
      def requires(item, effect)
        item&.merge(requires: effect)
      end

      # An attachment's link opens a download, so the menu says so outright.
      def download_item(path = paths.download_path)
        {label: I18n.t("factorin_library.file_browser.menu.download"), path: path, method: "GET"} if path
      end

      def disable_in_mirror(item)
        return item unless item && read_only?

        item.merge(disabled: true, disabled_reason: disabled_reason)
      end

      # An entry that makes something IN this folder: disabled where nothing
      # may land, with the same reason as the writing entries — which is a
      # different question from whether the folder's own row is read-only. A
      # mirror's root is the one place the two answers differ.
      def disable_unless_accepting(item)
        return item if item.nil? || accepts_children

        item.merge(disabled: true, disabled_reason: disabled_reason)
      end

      def directory_delete_item(**navigation)
        delete_item(paths.directory_delete_path,
          confirm: I18n.t("factorin_library.file_browser.menu.confirm_delete_directory", name: name), **navigation)
      end

      def navigation_after_delete
        {navigate_to: paths.delete_navigate_to, navigate_frame: navigate_frame.presence}.compact
      end
    end

    class SkillMenu < Base
      private

      def build
        [new_file_item(node.dig(:add_action, :path)), *links.link_items,
          delete_item(paths.delete_path, confirm: I18n.t("factorin_library.file_browser.menu.confirm_delete_skill"),
            navigate_to: paths.delete_navigate_to)]
      end
    end

    # A folder inside a skill. Its links are the skill's, so it copies none of
    # its own.
    class SkillFolderMenu < Base
      private

      def build
        [new_file_item(node.dig(:add_action, :path)), directory_delete_item]
      end
    end

    # An ordinary folder, and the library root, which is the same menu minus
    # the row-level items the root has no row for.
    class FolderMenu < Base
      private

      def build
        [*new_item_actions, *links.path_items,
          delete_item(paths.delete_path, confirm: I18n.t("factorin_library.file_browser.menu.confirm_delete_folder", name: name),
            navigate_to: paths.delete_navigate_to)]
      end

      # Everything this folder can start, in the order the tree worked out
      # (LibraryTreeComponent): a folder makes notes, prompts and skills, and
      # the library root whatever else its host adds there. The menu keeps no
      # list of kinds of its own and no rule about which folders offer what.
      def new_item_actions
        Array(node[:new_item_actions]).map do |action|
          disable_unless_accepting({
            label: I18n.t("factorin_library.file_browser.menu.new_item", kind: action[:label].downcase),
            badge: action[:badge],
            # The badge's classes come from the component that draws it
            # everywhere else, so a badge in the menu is the page's. The JS
            # only places the span (context_menu#createMenu).
            badge_classes: (Ui::KindBadgeComponent.new(label: action[:badge], tone: :kind).badge_classes if action[:badge]),
            path: action[:path],
            method: "GET",
            target_frame: action[:full_page] ? nil : link_target_frame
          }.compact)
        end
      end
    end

    class SkillFileMenu < Base
      private

      def build
        [requires(new_file_item, :write), *links.path_items,
          requires(delete_item(paths.delete_path, confirm: I18n.t("factorin_library.file_browser.menu.confirm_delete_skill_file")), :delete)]
      end
    end

    # Content files — note, prompt, attachment. An attachment has no editor
    # page, so downloading it is the only way to open it; the other two are the
    # pair conversion moves between.
    class ContentFileMenu < Base
      private

      def build
        [download_item, *links.path_items, *links.link_items,
          requires(delete_item(paths.delete_path, confirm: I18n.t("factorin_library.file_browser.menu.confirm_delete_content", kind: ContentItem.kind_label(kind).downcase),
            navigate_to: paths.delete_navigate_to), :delete)]
      end
    end
  end
end
