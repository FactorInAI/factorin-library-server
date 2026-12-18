# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # No folder is reserved and position decides nothing: every folder in the
  # library is an ordinary place, and each one can start any kind. A skill's
  # subtree is the exception — its files belong to the skill, so the "new X
  # here" actions stop at its edge. What a host adds at the root
  # (LibraryTreeComponent#root_actions) is the host's to test.
  class NewItemActionsTest < ViewComponent::TestCase
    include Rails.application.routes.url_helpers

    # Every kind a folder holds, as the menu names them.
    CONTENT = %w[attachment folder note prompt skill].freeze

    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Actions Orchard", owner: @owner)
      @tasks = create_folder!(library: @library, name: "tasks")
      @open = create_folder!(library: @library, parent: @tasks, name: "open")
      @github_search = create_skill!(library: @library, name: "github-search")
      @data_analysis = create_skill!(library: @library, name: "data-analysis")
      @scripts = create_folder!(library: @library, parent: @data_analysis, name: "scripts")
    end

    def library_tree
      LibraryTreeComponent.new(library: @library, context_menu_enabled: true).decorated_tree
    end

    def child(tree, name)
      tree[:children].find { |node| node[:name] == name }
    end

    # The path a folder offers for starting one kind, or nil when it offers none.
    def new_path(node, label)
      Array(node[:new_item_actions]).find { |action| action[:label] == label }&.dig(:path)
    end

    def offered(node)
      Array(node[:new_item_actions]).map { |action| action[:label] }
    end

    # What each kind is called comes from the locale, so the structural tests
    # ask for it rather than pinning the word. The word itself is pinned once,
    # in "a note is called a note".
    def label(kind)
      (kind == "folder") ? "Folder" : ContentItem.kind_label(kind)
    end

    def content_labels = CONTENT.map { label(it) }

    # The menu on this node's own element — descendants render their own, so a
    # selector over the whole fragment would answer for the wrong node.
    def own_context_menu(node)
      render_inline NodeComponent.new(node: node, resolver: LibraryNodeResolver.new, context_menu_enabled: true)
      raw = page.first("div")["data-context-menu-items-value"]
      raw && JSON.parse(raw)
    end

    # -- Every folder can start every kind -----------------------------------

    test "the library root offers every kind it can start" do
      offered_labels = offered(library_tree)

      assert_empty content_labels - offered_labels
    end

    test "an ordinary folder offers every kind, and nothing else" do
      assert_equal content_labels, offered(child(library_tree, @tasks.name))
    end

    test "a nested folder is no different from its parent" do
      nested = child(child(library_tree, @tasks.name), @open.name)

      assert_equal content_labels, offered(nested)
    end

    # -- The folder a new item lands in --------------------------------------

    test "the library root files into the library root, naming no folder" do
      assert_equal library_root_path(@library.slug, mode: "new", kind: "note"), new_path(library_tree, label("note"))
    end

    test "a folder files into itself, by folder id" do
      tasks = child(library_tree, @tasks.name)

      %w[note prompt skill].each do |kind|
        assert_equal(
          library_root_path(@library.slug, mode: "new", kind: kind, folder_id: @tasks.id),
          new_path(tasks, label(kind)),
          "New #{label(kind)} would have landed outside #{@tasks.name}/"
        )
      end
      assert_equal library_new_folder_path(@library.slug, folder_id: @tasks.id), new_path(tasks, "Folder")
    end

    test "a nested folder carries its own id, not its parent's" do
      nested = child(child(library_tree, @tasks.name), @open.name)

      assert_includes new_path(nested, label("note")), "folder_id=#{@open.id}"
    end

    # -- A skill's subtree belongs to the skill ------------------------------

    test "a skill folder offers a skill file, not the library kinds" do
      skill = child(library_tree, @github_search.name)

      assert_equal ["File"], offered(skill)
      assert_equal LibraryPathBuilder.page_path("github-search", library: @library.slug, mode: :new_file),
        skill[:add_action][:path]
    end

    test "and a folder inside a skill is the same, starting the file in itself" do
      inner = child(child(library_tree, @data_analysis.name), @scripts.name)
      assert inner, "the skill has a subfolder"

      assert_equal ["File"], offered(inner)
      assert_equal LibraryPathBuilder.page_path("data-analysis", library: @library.slug, mode: :new_file,
        directory: "scripts/"), inner[:add_action][:path]
    end

    # -- Naming ---------------------------------------------------------------

    # The kind stays "note" in the code, the schema and the API; a person
    # reading the menu sees a note. One place sets it — the locale — and this is
    # where that choice is stated.
    test "a note is called a note" do
      assert_equal "Note", ContentItem.kind_label("note")
      assert_equal ["Attachment", "Folder", "Note", "Prompt", "Skill"], offered(child(library_tree, @tasks.name))
    end

    # -- Context menus --------------------------------------------------------

    # A folder is a real row, so its menu carries what you can do *to* it —
    # copy its path, delete it — after what you can start inside it.
    test "the context menu carries the same actions the node offers" do
      assert_equal content_labels.map { "New #{it.downcase}" } + ["Copy path", "Delete"],
        own_context_menu(child(library_tree, @tasks.name)).map { |item| item["label"] }
    end

    # Every node handles its own right-click, so the event never reaches an
    # ancestor whose menu belongs elsewhere — a skill's menu is the skill's.
    test "a skill folder renders its own menu, offering a skill file" do
      labels = own_context_menu(child(library_tree, @github_search.name)).map { |i| i["label"] }

      assert_includes labels, "New file"
      refute_includes labels, "New #{label("note").downcase}"
    end

    # ── Order ────────────────────────────────────────────────────────────────

    # Alphabetical, assembled from more than one source — the content kinds,
    # Folder, and at the library root whatever its host adds — and sorted once
    # at the end so they cannot drift apart.
    test "the library root offers every kind in alphabetical order" do
      offered_labels = offered(library_tree)

      assert_equal offered_labels.sort, offered_labels
      assert_equal "Attachment", offered_labels.first
    end

    test "a plain folder offers its kinds alphabetically too" do
      offered_labels = offered(child(library_tree, @tasks.name))

      assert_equal offered_labels.sort, offered_labels
      assert_equal "Attachment", offered_labels.first
    end

    # The library root's own row starts what its host adds there, in the same
    # sorted list.
    test "a host's root actions join the root's list, and only the root's" do
      tree = Class.new(LibraryTreeComponent) do
        def root_actions = [{label: "Board", path: "/boards/new", full_page: true}]
      end.new(library: @library).decorated_tree

      assert_includes offered(tree), "Board"
      assert_equal offered(tree).sort, offered(tree)
      refute_includes offered(child(tree, @tasks.name)), "Board"
    end

    test "a library closed to writes starts nothing anywhere" do
      @library.stub(:read_only?, true) do
        tree = library_tree

        assert_empty tree[:new_item_actions]
        assert_empty child(tree, @tasks.name)[:new_item_actions]
        assert_nil child(tree, @github_search.name)[:add_action]
      end
    end
  end
end
