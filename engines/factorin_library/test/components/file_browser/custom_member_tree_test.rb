# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # A custom member's sidebar: the same tree any member sees, narrowed to what
  # their grants read and hung where each folder's path says. The folders on
  # the way — passages — are names and nothing else: no page, no menu, nothing
  # to drag or drop, and nothing to start. What a grant's role writes is
  # writable from the granted folder down, and nowhere else.
  class CustomMemberTreeTest < ViewComponent::TestCase
    setup do
      @library = create_library!(name: "Custom Orchard", owner: create_user!("owner"))
      @person = create_user!("person")

      @clients = create_folder!(library: @library, name: "Clients")
      @acme = create_folder!(library: @library, parent: @clients, name: "Acme")
      @notes = create_folder!(library: @library, parent: @acme, name: "Notes")
      @other = create_folder!(library: @library, parent: @acme, name: "Other")
      create_note!(library: @library, folder: @acme, name: "private.md")
      create_note!(library: @library, folder: @notes, name: "shared.md")
    end

    def tree_for(user = @person)
      LibraryTreeComponent.new(library: Library.find(@library.id), user: user, context_menu_enabled: true).decorated_tree
    end

    def child(node, name) = node[:children].find { |n| n[:name] == name }

    def dig_to(tree, *names) = names.reduce(tree) { |node, name| child(node, name) }

    test "a custom member with no grant sees an empty tree that starts nothing" do
      add_member!(@library, @person, role: "custom")

      tree = tree_for

      assert_empty tree[:children]
      assert tree[:read_only]
      refute tree[:accepts_children]
      assert_nil tree[:add_action]
      assert_empty tree[:new_item_actions]
    end

    test "the granted folder hangs under its ancestors, which are passages" do
      grant!(@person, @notes)

      tree = tree_for
      clients = child(tree, "Clients")
      acme = child(clients, "Acme")
      notes = child(acme, "Notes")

      assert_equal ["Clients"], tree[:children].map { |n| n[:name] }, "nothing else at the root, file or folder"
      assert notes, "the granted folder is drawn where its path says"
      [clients, acme].each do |passage|
        assert passage[:passage]
        assert passage[:read_only]
        assert_nil passage[:path], "a passage opens no page"
        assert_nil passage[:item_path]
        assert_empty passage[:new_item_actions]
        assert_nil passage[:add_action]
        assert_nil passage[:droppable_config]
      end
      assert_nil child(acme, "Other"), "a sibling of the granted folder is not drawn"
      assert_empty acme[:children].select { |n| n[:type] == :file }, "a passage lists no file"
      assert_equal ["shared.md"], notes[:children].map { |n| n[:name] }
      assert_equal LibraryPathBuilder.page_path(@notes.path, library: @library.slug), notes[:path]
    end

    test "a viewer grant reads: the folder and its files are read-only, shared rather than synced" do
      grant!(@person, @notes, role: "viewer")

      notes = dig_to(tree_for, "Clients", "Acme", "Notes")
      shared = child(notes, "shared.md")

      refute notes[:passage]
      assert notes[:read_only]
      refute notes[:accepts_children]
      assert_equal :shared, notes[:read_only_reason]
      assert_empty notes[:new_item_actions]
      assert_equal({write: NodeMenu.disabled_when_shared, delete: NodeMenu.disabled_when_shared}, notes[:file_refusals],
        "and so are its files, said by the folder")
      assert_empty shared.slice(:read_only, :read_only_reason, :role_deletes)
    end

    test "an editor grant writes from the granted folder down, and does not delete" do
      drafts = create_folder!(library: @library, parent: @notes, name: "Drafts")
      grant!(@person, @notes, role: "editor")

      tree = tree_for
      notes = dig_to(tree, "Clients", "Acme", "Notes")

      assert tree[:read_only], "the library root is not theirs to write"
      assert_empty tree[:new_item_actions]
      assert child(tree, "Clients")[:passage], "a grant below a passage does not open it"

      refute notes[:read_only]
      assert notes[:accepts_children]
      assert_nil notes[:read_only_reason]
      assert_includes notes[:new_item_actions].map { |action| action[:label] }, "Folder"
      assert_equal @notes.id, notes.dig(:droppable_config, :payload, :folder_id)
      assert_equal false, notes[:role_deletes]

      assert_equal({delete: NodeMenu.disabled_delete_for_role}, notes[:file_refusals], "shared.md is written, not deleted")
      refute child(notes, drafts.name)[:read_only], "and everything under it"
    end

    test "a member grant deletes inside the granted folder" do
      grant!(@person, @notes, role: "member")

      notes = dig_to(tree_for, "Clients", "Acme", "Notes")

      refute notes[:read_only]
      assert_equal false, notes[:role_deletes], "the granted folder is its parent's to delete"
      assert_empty notes[:file_refusals], "shared.md is theirs to delete"
    end

    test "two grants draw two folders, each at its own role" do
      grant!(@person, @notes, role: "editor")
      grant!(@person, @other, role: "viewer")

      acme = dig_to(tree_for, "Clients", "Acme")

      assert acme[:passage]
      refute child(acme, "Notes")[:read_only]
      assert child(acme, "Other")[:read_only]
    end

    # A grant only raises: a Viewer's tree is the whole library, read-only for
    # the role's reason, and writable where a grant says so.
    test "a viewer with an editor grant sees the whole library and writes in the granted folder" do
      grant!(@person, @notes, role: "editor", library_role: "viewer")

      tree = tree_for
      acme = dig_to(tree, "Clients", "Acme")
      notes = child(acme, "Notes")

      refute acme[:passage], "a whole member's tree has no passages"
      assert child(acme, "private.md"), "and holds everything"
      assert acme[:read_only]
      assert_equal :role, acme[:read_only_reason]
      refute notes[:read_only]
      assert notes[:accepts_children]
      assert child(acme, "Other")[:read_only]
    end

    # A library closed to writes closes every write, a grant's included.
    test "an editor grant writes nothing in a library closed to writes" do
      grant!(@person, @notes, role: "editor")
      library = Library.find(@library.id)

      library.stub(:read_only?, true) do
        tree = LibraryTreeComponent.new(library: library, user: @person, context_menu_enabled: true).decorated_tree
        notes = dig_to(tree, "Clients", "Acme", "Notes")

        assert_empty notes[:new_item_actions]
      end
    end

    test "a passage row has no menu and is neither draggable nor droppable" do
      grant!(@person, @notes)

      render_inline(LibraryTreeComponent.new(library: @library, user: @person, context_menu_enabled: true))

      row = page.find(".file-browser-folder[data-folder-key$='Clients']")
      assert_nil row["data-context-menu-items-value"], "a passage has no context menu"
      assert_nil row["data-draggable"], "a passage is not dragged"
      # Nothing in a menu acts on the passage: a granted folder below copies
      # its own path, which runs through it, but no item addresses it.
      assert_no_selector ".file-browser-folder[data-context-menu-items-value*='#{@clients.id}']"
      assert_no_selector "a", exact_text: "Clients"
      assert_selector "a", text: "Notes"
      assert_no_text "Other"
      assert_no_text "private.md"
    end
  end
end
