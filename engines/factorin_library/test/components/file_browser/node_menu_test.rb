# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # Which family a library row belongs to, as the library's resolver picks it,
  # and what that family's menu offers. A host's tree brings families of its
  # own on NodeMenu::Base, and tests them with its tree.
  class NodeMenuTest < ActiveSupport::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Menu Orchard", owner: @owner)
      @folder = create_folder!(library: @library, name: "tasks")
    end

    def resolver = LibraryNodeResolver.new

    def node(kind:, type: :folder, subscope: nil, name: "thing", ref: {}, **extra)
      {
        type: type,
        name: name,
        display_name: name,
        ref: {kind: kind, subscope: subscope, library_slug: @library.slug}.merge(ref).compact,
        children: []
      }.merge(extra)
    end

    def menu(node, **options)
      resolver.menu_for(node,
        paths: resolver.paths_for(node),
        links: resolver.links_for(node, label: node[:name]),
        **options)
    end

    def menu_for(node, **) = menu(node, **).items

    def labels(node, **) = menu_for(node, **).map { |item| item[:label] }

    # ── Family dispatch ───────────────────────────────────────────────────────

    test "each kind lands on its own family" do
      assert_instance_of NodeMenu::SkillMenu, menu(node(kind: "skill"))
      assert_instance_of NodeMenu::FolderMenu, menu(node(kind: "folder"))
      assert_instance_of NodeMenu::FolderMenu, menu(node(kind: "library"))
      assert_instance_of NodeMenu::SkillFolderMenu, menu(node(kind: "skill_folder", subscope: "skill"))
      assert_instance_of NodeMenu::SkillFileMenu, menu(node(kind: "skill_file", type: :file))
      assert_instance_of NodeMenu::ContentFileMenu, menu(node(kind: "note", type: :file))
    end

    # A kind the tree grows later falls to a family rather than raising.
    test "an unknown kind still gets a menu" do
      assert_instance_of NodeMenu::FolderMenu, menu(node(kind: "brand_new"))
      assert_instance_of NodeMenu::ContentFileMenu, menu(node(kind: "brand_new", type: :file))
    end

    test "a folder inside a skill is deletable with everything under it" do
      folder = node(kind: "skill_folder", subscope: "skill", name: "scripts", full_path: "scripts",
        ref: {skill_path: "data-analysis"})

      delete = menu_for(folder).find { |item| item[:label] == "Delete" }

      assert delete
      assert_match(/'scripts\/' and all its files/, delete[:confirm])
      assert_equal "/#{@library.slug}/data-analysis/scripts?mode=destroy_directory", delete[:path]
    end

    # ── The rules that hold across every family ───────────────────────────────

    test "an item with no path is dropped rather than drawn dead" do
      # NodePaths answers nil for a node missing what its routes need, and a
      # content file with no ids is exactly that.
      bare = {type: :file, name: "x", ref: {kind: "note"}, children: []}

      assert_empty menu_for(bare)
    end

    test "a writing entry inside a mirror is disabled, not removed" do
      folder = node(kind: "folder", read_only: true, ref: {folder_id: @folder.id},
        new_item_actions: [{label: "Note", path: "/new"}])

      new_note = menu_for(folder, accepts_children: false).find { |item| item[:label] == "New note" }

      assert new_note, "the entry stays on the menu"
      assert new_note[:disabled]
      assert_equal NodeMenu.disabled_in_mirror, new_note[:disabled_reason]
    end

    test "a custom member outside what a grant lets them write is told it is shared, not synced" do
      folder = node(kind: "folder", read_only: true, read_only_reason: :shared,
        new_item_actions: [{label: "Note", path: "/new"}])

      new_note = menu_for(folder, accepts_children: false).find { |item| item[:label] == "New note" }

      assert_equal NodeMenu.disabled_when_shared, new_note[:disabled_reason]
    end

    # Folder#removable_locally?: removing a mirror's own root is the person's
    # to do, even where every other row in it is read-only.
    test "a mirror root keeps a live delete" do
      folder = node(kind: "folder", read_only: true, mirror_root: true, ref: {folder_id: @folder.id})

      delete = menu_for(folder).find { |item| item[:label] == "Delete" }

      assert delete
      assert_nil delete[:disabled]
    end

    test "a custom member's read-only mirror row does not get that exemption" do
      folder = node(kind: "folder", read_only: true, mirror_root: true, read_only_reason: :shared,
        ref: {folder_id: @folder.id})

      delete = menu_for(folder).find { |item| item[:label] == "Delete" }

      assert delete[:disabled]
      assert_equal NodeMenu.disabled_when_shared, delete[:disabled_reason]
    end

    test "a viewer is told the role is read-only, and keeps no delete on a mirror root" do
      folder = node(kind: "folder", read_only: true, mirror_root: true, read_only_reason: :role,
        ref: {folder_id: @folder.id}, new_item_actions: [{label: "Note", path: "/new"}])

      items = menu_for(folder, accepts_children: false)

      assert_equal NodeMenu.disabled_for_role, items.find { |item| item[:label] == "New note" }[:disabled_reason]
      assert_equal NodeMenu.disabled_for_role, items.find { |item| item[:label] == "Delete" }[:disabled_reason]
    end

    test "an editor's delete is disabled with the role's reason, and nothing else is" do
      folder = node(kind: "folder", role_deletes: false, ref: {folder_id: @folder.id},
        new_item_actions: [{label: "Note", path: "/new"}])

      items = menu_for(folder)
      delete = items.find { |item| item[:label] == "Delete" }

      assert delete[:disabled]
      assert_equal NodeMenu.disabled_delete_for_role, delete[:disabled_reason]
      assert_nil items.find { |item| item[:label] == "New note" }[:disabled]
    end

    # A root action a host adds wears its badge in the menu, in the classes
    # the badge has everywhere else, and a full page leaves the file's frame.
    test "a folder's menu copies its path, before its delete; the root's does not" do
      folder = node(kind: "folder", ref: {folder_id: SecureRandom.uuid, path: "Projects/Plans"})
      items = menu_for(folder)
      copy = items.find { |item| item[:label] == "Copy path" }

      assert_equal "Projects/Plans", copy[:clipboard_text]
      assert_operator items.index(copy), :<, items.index { |item| item[:label] == "Delete" }
      refute_includes labels(node(kind: "library")), "Copy path"
    end

    test "a new item action keeps its badge and its frame" do
      folder = node(kind: "library", new_item_actions: [
        {label: "Note", path: "/new"},
        {label: "Board", path: "/boards/new", badge: "Plus", full_page: true}
      ])

      items = menu_for(folder, link_target_frame: "main_content")
      board = items.find { |item| item[:label] == "New board" }
      new_note = items.find { |item| item[:label] == "New note" }

      assert_equal "Plus", board[:badge]
      assert_equal Ui::KindBadgeComponent.new(label: "Plus", tone: :kind).badge_classes, board[:badge_classes]
      assert_nil board[:target_frame]
      assert_equal "main_content", new_note[:target_frame]
      assert_nil new_note[:badge]
    end
  end
end
