# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # A member's sidebar under a role (LibraryRole): a Viewer reads the whole
  # tree and writes nowhere in it; an Editor writes everywhere and removes
  # nothing.
  class RoleTreeTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Role Orchard", owner: @owner)
      @folder = create_folder!(library: @library, name: "tasks")
    end

    def component_for(role)
      user = create_user!(role)
      add_member!(@library, user, role: role)
      LibraryTreeComponent.new(library: @library, user: user, context_menu_enabled: true)
    end

    def tree_for(role) = component_for(role).decorated_tree

    def child(node, name) = node[:children].find { |n| n[:name] == name }

    test "a viewer's tree is read-only from the root, for the role's reason" do
      tree = tree_for("viewer")
      folder = child(tree, @folder.name)

      assert tree[:read_only]
      refute tree[:accepts_children]
      assert folder[:read_only]
      assert_equal :role, folder[:read_only_reason]
    end

    test "an editor's tree is writable, and its rows say the role does not delete" do
      tree = tree_for("editor")
      folder = child(tree, @folder.name)

      refute folder[:read_only]
      assert_equal false, folder[:role_deletes]
    end

    test "a member's tree writes and deletes" do
      folder = child(tree_for("member"), @folder.name)

      refute folder[:read_only]
      assert folder[:role_deletes]
    end

    # A file's row says nothing about who is looking: what the viewer may do
    # to the files in a folder is the folder's, said for their role.
    test "a folder refuses a viewer's role the writes and deletes on its files" do
      refusals = child(tree_for("viewer"), @folder.name)[:file_refusals]

      assert_equal({write: NodeMenu.disabled_for_role, delete: NodeMenu.disabled_for_role}, refusals)
    end

    test "a folder refuses an editor's role only the delete on its files" do
      assert_equal({delete: NodeMenu.disabled_delete_for_role}, child(tree_for("editor"), @folder.name)[:file_refusals])
    end

    test "a folder refuses a member nothing on its files" do
      assert_empty child(tree_for("member"), @folder.name)[:file_refusals]
    end

    # Drawn where the menu of a file in it reads them: the list its row sits in.
    test "the refusals are drawn on the list the folder's files sit in" do
      create_note!(library: @library, folder: @folder, name: "Plan.md")
      render_inline(component_for("viewer"))

      row = page.find("#file_browser_node_#{ContentItem.find_by!(name: "Plan.md").id}", visible: :all)
      list = row.find(:xpath, "..", visible: :all)
      assert_equal({"write" => NodeMenu.disabled_for_role, "delete" => NodeMenu.disabled_for_role},
        JSON.parse(list["data-file-refusals"]))
    end

    # The rows LibraryTreeBroadcaster sends say nothing about who is looking,
    # so every tree drawn whole takes them, whatever the role and the grants.
    test "every whole tree takes the library's stream" do
      %w[viewer editor member admin].each do |role|
        assert_equal LibraryTreeBroadcaster.stream_for(@library), component_for(role).live_stream, role
      end

      user = create_user!("granted")
      grant!(user, @folder, role: "member", library_role: "viewer")
      assert_equal LibraryTreeBroadcaster.stream_for(@library), LibraryTreeComponent.new(library: @library, user: user).live_stream
    end

    test "a custom member's narrowed tree listens to no stream" do
      user = create_user!("custom")
      grant!(user, @folder)

      assert_nil LibraryTreeComponent.new(library: @library, user: user).live_stream
    end
  end
end
