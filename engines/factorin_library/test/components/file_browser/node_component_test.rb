# frozen_string_literal: true

require "test_helper"

# One row of a tree and the rows under it, as any tree hands it a node
# (file_browser/README.md has the node's keys). The marks a host draws on a
# file's icon are the host's to test.
module FileBrowser
  class NodeComponentTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Row Orchard", owner: @owner)
    end

    def resolver = LibraryNodeResolver.new

    def draw(node, **options)
      render_inline NodeComponent.new(node: node, resolver: resolver, **options)
    end

    def component(node) = NodeComponent.new(node: node, resolver: resolver)

    def note_index
      @note_index ||= create_note!(library: @library, name: "Plan.md").item.index
    end

    def note_node(index = note_index)
      {type: :file, name: index.name, path: "/notes/#{index.path}", ref: {kind: "note"}, object: index}
    end

    # ── A file ─────────────────────────────────────────────────────────────

    test "a file links to its path, named without its .md" do
      draw({type: :file, name: "note.md", path: "/notes/123", ref: {kind: "note"}})

      assert_selector "a[href='/notes/123']", text: "note"
      assert_no_text "note.md"
    end

    test "a content item's row carries the id the broadcaster targets" do
      draw(note_node)

      assert_selector "div#file_browser_node_#{note_index.content_item_id}"
      assert_equal "file_browser_node_#{note_index.content_item_id}", NodeComponent.dom_id_for(note_index.content_item)
    end

    test "a note at rest wears its kind's page" do
      draw(note_node)

      assert_selector "svg[data-icon='file'].text-info"
    end

    # The one state the core marks: the file changed and nobody has said yes.
    test "unaccepted work wears the page with a mark" do
      note_index.update!(ai_status: "unaccepted")
      draw(note_node)

      assert_selector "svg[data-icon='file-check']"
    end

    test "a skill file wears its extension's icon, without its hue" do
      draw({type: :file, name: "example.yml", path: "/skills/test/references/example.yml", ref: {kind: "skill_file"}})

      assert_selector "a[href='/skills/test/references/example.yml']", text: "example.yml"
      assert_no_selector "svg.text-info"
    end

    test "a row is not underlined" do
      draw({type: :file, name: "note.md", path: "/notes/1", ref: {kind: "prompt"}})

      # Decoration propagates from the link to everything in it and cannot be
      # canceled further down, so the badges after the name are only free of
      # it if the row itself is.
      assert_selector "a.no-underline"
    end

    # ── A folder ───────────────────────────────────────────────────────────

    test "a folder is a disclosure, open by default" do
      draw({type: :folder, name: "Projects"})

      assert_selector "details[open]", visible: :all
      assert_selector ".file-browser-folder-row button[data-caret][aria-expanded=true]"
      assert_selector ".file-browser-folder-row", text: "Projects"
    end

    # A link or a button inside a <summary> is interactive content inside
    # interactive content, which browsers report: the row sits beside the
    # <details>, which only holds whether the folder is open.
    test "a folder's row is not a summary, and its caret is a button" do
      draw({type: :folder, name: "Projects", path: "/projects"})

      assert_no_selector "summary"
      assert_selector ".file-browser-folder-row button[type=button][data-caret][aria-label=Projects]"
      assert_selector ".file-browser-folder-row a[href='/projects']"
    end

    test "a folder can be closed by default" do
      draw({type: :folder, name: "Projects", open_by_default: false})

      refute_selector "details[open]", visible: :all
      assert_selector "button[data-caret][aria-expanded=false]"
    end

    test "a folder with a path links its name" do
      draw({type: :folder, name: "Projects", path: "/projects"})

      assert_selector "a[href='/projects']", text: "Projects"
    end

    test "a folder without a path is a label with its count" do
      draw({type: :folder, name: "Projects", children: [
        {type: :file, name: "one.md", path: "/projects/1"},
        {type: :file, name: "two.md", path: "/projects/2"}
      ]})

      assert_no_selector ".file-browser-folder-row a"
      assert_selector ".file-browser-folder-row", text: "Projects"
      assert_text "(2)"
    end

    test "a folder draws its children, and theirs" do
      draw({type: :folder, name: "Root", children: [
        {type: :file, name: "one.md", path: "/one"},
        {type: :folder, name: "Subfolder", children: [{type: :file, name: "nested.md", path: "/nested"}]}
      ]})

      assert_selector "a[href='/one']", text: "one"
      assert_selector ".file-browser-folder .file-browser-folder", text: "Subfolder"
      assert_selector "a[href='/nested']", text: "nested"
    end

    test "folder? tells a folder from a file" do
      assert component({type: :folder, name: "Test"}).folder?
      refute component({type: :file, name: "Test", path: "/"}).folder?
    end

    def skill_folder_node
      {type: :folder, name: "github-search", display_name: "github-search", ref: {kind: "skill"}, children: []}
    end

    test "a skill folder's badge sits at the end of the row, not inside the truncating name" do
      draw(skill_folder_node)

      # The name span truncates; a badge inside it gets clipped with a long
      # folder name, which is why it lives outside as a prompt's does.
      assert_selector "span.truncate", text: "github-search"
      assert_no_selector "span.truncate span", text: "Skill"
      assert_selector "span", text: "Skill"
    end

    test "a skill folder's chevron takes the same blue a note's page does" do
      draw(skill_folder_node)

      assert_selector "[data-caret].text-info svg[data-icon=caret-down]"
    end

    test "an ordinary folder's chevron stays gray" do
      draw({type: :folder, name: "notes", display_name: "notes", children: []})

      assert_selector "[data-caret].text-disabled-foreground svg[data-icon=caret-down]"
      assert_no_selector "[data-caret].text-info"
    end

    # ── What a tree adds to a row ──────────────────────────────────────────

    test "a node's badges follow the kind's own, in their tones" do
      draw({type: :folder, name: "deploy", ref: {kind: "skill"}, children: [],
        badges: [{label: "Shared", tone: :success}, {label: "Pinned"}]})

      labels = page.all(".file-browser-folder-row span.inline-block").map(&:text)
      assert_equal ["Skill", "Shared", "Pinned"], labels
      assert_selector "span.bg-success-container", text: "Shared"
      assert_selector "span.bg-muted", text: "Pinned"
    end

    test "a file's badges follow its name too" do
      draw({type: :file, name: "Plan.md", path: "/plan", ref: {kind: "prompt"}, badges: [{label: "Pinned"}]})

      assert_equal ["Prompt", "Pinned"], page.all("a span.inline-block").map(&:text)
    end

    test "a node's trailing HTML and row classes are drawn on its row" do
      trailing = ActiveSupport::SafeBuffer.new("<span class='trailing-mark'>12 KB</span>")
      draw({type: :file, name: "big.bin", path: "/big", trailing: trailing, row_classes: "row-tint"})

      assert_selector ".file-browser-file.row-tint a span.trailing-mark", text: "12 KB"
    end

    test "a row with no extras draws none" do
      draw({type: :file, name: "plain.md", path: "/plain", ref: {kind: "note"}})

      assert_no_selector "span.inline-block"
    end
  end
end

# LibraryTreeComponent#decorate: the node hash is rebuilt there, key by key,
# so a key it forgets is dropped silently. Folders are real rows: `name` and
# `display_name` are the same stored string.
module FileBrowser
  class LibraryTreeComponentDecorationTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Decoration Orchard", owner: @owner)
      @tasks = create_folder!(library: @library, name: "tasks")
      @open = create_folder!(library: @library, parent: @tasks, name: "open")
      create_note!(library: @library, folder: @open, name: "Test Task One.md")
      create_skill!(library: @library, name: "github-search")
    end

    def tree_component(**options) = LibraryTreeComponent.new(library: @library, **options)

    test "decorate preserves display_name for folder nodes" do
      node = {type: :folder, name: "notes", display_name: "Notes",
              ref: {kind: "folder", library_slug: @library.slug}, children: []}

      assert_equal "Notes", tree_component.decorate(node)[:display_name]
    end

    test "decorate preserves display_name for the library root node" do
      node = {type: :folder, name: @library.slug, display_name: @library.name, ref: {kind: "library"}, children: []}

      assert_equal @library.name, tree_component.decorate(node)[:display_name]
    end

    test "decorate keeps a host's badges on a folder" do
      node = {type: :folder, name: "notes", ref: {kind: "folder", library_slug: @library.slug},
              badges: [{label: "Pinned"}], children: []}

      assert_equal [{label: "Pinned"}], tree_component.decorate(node)[:badges]
    end

    # The decorator rebuilds a folder key by key, so a key the builder leaves
    # unsaid arrives as an explicit nil. A root whose accepts_children arrived
    # that way would read as "takes nothing": every New item grayed, for every
    # member, with the mirror's reason on it.
    test "a member's library root offers every New item live" do
      tree = tree_component(user: @owner, context_menu_enabled: true)
      root = NodeComponent.new(node: tree.decorated_tree, resolver: tree.resolver, context_menu_enabled: true)
      items = root.context_menu_data

      assert items.any? { |item| item[:label] == "New folder" }, items.inspect
      assert items.none? { |item| item[:disabled] }, items.inspect
    end

    test "the decorated tree is the tree's root" do
      assert tree_component.decorated_tree[:root]
    end

    test "the decorated tree carries real folder and file names as display_name" do
      tree = tree_component.decorated_tree

      tasks = tree[:children].find { |c| c[:name] == "tasks" }
      assert_equal "tasks", tasks[:display_name]

      open_folder = tasks[:children].find { |c| c[:name] == "open" }
      assert_equal "open", open_folder[:display_name]

      task_file = open_folder[:children].find { |c| c[:name] == "Test Task One.md" }
      assert_equal "Test Task One.md", task_file[:display_name]

      skill = tree[:children].find { |c| c[:name] == "github-search" }
      assert_equal "github-search", skill[:display_name]
    end

    test "every row links to its page at its library path" do
      tree = tree_component.decorated_tree
      tasks = tree[:children].find { |c| c[:name] == "tasks" }
      task_file = tasks[:children].find { |c| c[:name] == "open" }[:children].first

      assert_equal "/#{@library.slug}", tree[:path]
      assert_nil tree[:item_path], "the root is not a row you select"
      assert_equal LibraryPathBuilder.page_path("tasks", library: @library.slug), tasks[:path]
      assert_equal tasks[:path], tasks[:item_path]
      assert_equal LibraryPathBuilder.page_path("tasks/open/Test Task One.md", library: @library.slug), task_file[:path]
    end

    test "no library draws no tree" do
      assert_nil LibraryTreeComponent.new(library: nil).decorated_tree
    end
  end
end
