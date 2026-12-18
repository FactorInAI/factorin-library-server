# frozen_string_literal: true

require "test_helper"

# The node-hash contract of the library's tree, one node per kind. Each test
# hands the row the hash file_browser/README.md documents, with the library's
# resolver, and asserts the two things a row promises: where its link goes,
# and what its context menu offers.
module FileBrowser
  class LibraryNodeResolverTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Resolver Orchard", owner: @owner)
      @slug = @library.slug
    end

    def resolver = LibraryNodeResolver.new

    def render_node(node, **options)
      render_inline NodeComponent.new(node: node, resolver: resolver, context_menu_enabled: true, draggable: true, **options)
    end

    def menu_items
      raw = page.first("div")["data-context-menu-items-value"]
      raw ? JSON.parse(raw) : []
    end

    def menu_item(label) = menu_items.find { |item| item["label"] == label }

    def menu_labels = menu_items.map { |item| item["label"] }

    # ── Which family each kind is ────────────────────────────────────────────

    test "each kind picks its own paths and links" do
      {
        "folder" => [NodePaths::FolderNodePaths, NodeLinks::FolderNodeLinks],
        "note" => [NodePaths::ContentItemNodePaths, NodeLinks::ContentItemNodeLinks],
        "attachment" => [NodePaths::ContentItemNodePaths, NodeLinks::ContentItemNodeLinks],
        "skill" => [NodePaths::SkillNodePaths, NodeLinks::SkillNodeLinks],
        "skill_file" => [NodePaths::SkillFileNodePaths, NodeLinks::SkillFileNodeLinks],
        "skill_folder" => [NodePaths::SkillFileNodePaths, NodeLinks::SkillFileNodeLinks],
        "library" => [NodePaths::Base, NodeLinks::Base]
      }.each do |kind, (paths, links)|
        node = {name: "x", ref: {kind: kind}}

        assert_instance_of paths, resolver.paths_for(node), kind
        assert_instance_of links, resolver.links_for(node, label: "x"), kind
      end
    end

    test "the navigate frame reaches every row's paths" do
      paths = LibraryNodeResolver.new(navigate_frame: "pane").paths_for({name: "x", ref: {kind: "note"}})

      assert_equal "pane", paths.navigate_frame
    end

    # ── Folder ───────────────────────────────────────────────────────────────

    test "a folder links to its own page, drags by id and offers delete by id" do
      folder = create_folder!(library: @library, name: "tasks")
      render_node(
        {
          type: :folder, name: folder.name, path: "/#{@slug}/tasks",
          ref: {kind: "folder", folder_id: folder.id, library_slug: @slug},
          new_item_actions: [{label: "Note", path: "/#{@slug}?kind=note&mode=new"}],
          children: []
        }
      )

      assert_selector "a[href='/#{@slug}/tasks']", text: folder.name
      assert_selector "div[data-folder-key='#{folder.name}']"
      assert_selector "div[data-draggable='true'][data-content-item-type='folder']" \
        "[data-directory-path='/#{@slug}/folders/#{folder.id}/move']"

      assert_equal ["New note", "Delete"], menu_labels
      assert_equal "/#{@slug}/folders/#{folder.id}", menu_item("Delete")["path"]
      assert_equal "DELETE", menu_item("Delete")["method"]
      assert_equal "/#{@slug}", menu_item("Delete")["navigate_to"]
    end

    # ── Skill folder ─────────────────────────────────────────────────────────

    test "a skill folder wears the Skill badge and is addressed by its path" do
      skill = create_skill!(library: @library, name: "data-analysis")
      render_node(
        {
          type: :folder, name: skill.name, path: "/#{@slug}/data-analysis",
          ref: {kind: "skill", skill_path: "data-analysis", folder_id: skill.id, library_slug: @slug},
          add_action: {label: "File", path: "/#{@slug}/data-analysis?mode=new_file"},
          children: []
        }
      )

      assert_selector "a[href='/#{@slug}/data-analysis']", text: "data-analysis"
      assert_text "Skill"
      assert_selector "div[data-content-item-type='skill'][data-directory-path='/#{@slug}/data-analysis?mode=move']"

      assert_equal ["New file", "Copy markdown link", "Copy wikilink", "Delete"], menu_labels
      assert_equal "/#{@slug}/data-analysis?mode=new_file", menu_item("New file")["path"]
      assert_equal "[data-analysis](data-analysis/SKILL.md)", menu_item("Copy markdown link")["clipboard_text"]
      assert_equal "[[data-analysis/SKILL.md|data-analysis]]", menu_item("Copy wikilink")["clipboard_text"]
      assert_equal "/#{@slug}/data-analysis", menu_item("Delete")["path"]
    end

    # ── Note ─────────────────────────────────────────────────────────────────

    test "a note links to its library page without the .md and offers links and delete" do
      folder = create_folder!(library: @library, parent: create_folder!(library: @library, name: "tasks"), name: "open")
      index = create_note!(library: @library, folder: folder, name: "Test Task One.md").item.index
      href = "/#{@slug}/tasks/open/Test%20Task%20One.md"
      render_node(
        {
          type: :file, name: index.name, path: href,
          ref: {kind: "note", content_item_id: index.content_item_id, library_slug: @slug},
          object: index
        }
      )

      assert_selector "##{NodeComponent.dom_id_for(index.content_item)}"
      assert_selector "a[href='#{href}'][data-file-browser-path-param='#{href}']", text: "Test Task One"
      assert_no_text "Test Task One.md"
      assert_selector "div[data-draggable='true'][data-content-item-id='#{index.content_item_id}']" \
        "[data-content-item-type='note'][data-directory-path='#{href}?mode=move']"

      assert_equal ["Copy path", "Copy markdown link", "Copy wikilink", "Delete"], menu_labels
      assert_equal "tasks/open/Test Task One.md", menu_item("Copy path")["clipboard_text"]
      assert_equal "[Test Task One](tasks/open/Test%20Task%20One.md)", menu_item("Copy markdown link")["clipboard_text"]
      assert_equal "[[tasks/open/Test%20Task%20One.md|Test Task One]]", menu_item("Copy wikilink")["clipboard_text"]
      assert_equal href, menu_item("Delete")["path"]
      assert_equal "Delete this note?", menu_item("Delete")["confirm"]
    end

    # ── Prompt ───────────────────────────────────────────────────────────────

    test "a prompt is a note with a Prompt badge" do
      index = create_prompt!(library: @library, name: "Test Prompt One.md").item.index
      href = "/#{@slug}/Test%20Prompt%20One.md"
      render_node(
        {
          type: :file, name: index.name, path: href,
          ref: {kind: "prompt", content_item_id: index.content_item_id, library_slug: @slug},
          object: index
        }
      )

      assert_selector "a[href='#{href}']", text: "Test Prompt One"
      assert_text "Prompt"
      assert_selector "div[data-content-item-type='prompt'][data-directory-path='#{href}?mode=move']"
      assert_equal ["Copy path", "Copy markdown link", "Copy wikilink", "Delete"], menu_labels
      assert_equal "Delete this prompt?", menu_item("Delete")["confirm"]
    end

    # ── Attachment ───────────────────────────────────────────────────────────

    test "an attachment keeps its extension and offers Download first" do
      attachment = Struct.new(:path, :id, :ai_status).new("images/photo.png", SecureRandom.uuid, nil)
      href = "/#{@slug}/images/photo.png"
      render_node(
        {
          type: :file, name: "photo.png", path: href,
          ref: {kind: "attachment", content_item_id: attachment.id, library_slug: @slug},
          object: attachment
        }
      )

      assert_selector "a[href='#{href}']", text: "photo.png"
      assert_selector "div[data-content-item-type='attachment'][data-directory-path='#{href}?mode=move']"

      assert_equal ["Download", "Copy path", "Copy markdown link", "Copy wikilink", "Delete"], menu_labels
      assert_equal "#{href}?mode=download", menu_item("Download")["path"]
      assert_equal "GET", menu_item("Download")["method"]
      assert_equal "[photo.png](images/photo.png)", menu_item("Copy markdown link")["clipboard_text"]
      assert_equal href, menu_item("Delete")["path"]
    end

    # ── Skill file ───────────────────────────────────────────────────────────

    test "a skill file is the skill path plus its own, and New file lands in its directory" do
      href = "/#{@slug}/data-analysis/scripts/analyze.py"
      render_node(
        {
          type: :file, name: "analyze.py", full_path: "scripts/analyze.py", path: href,
          ref: {kind: "skill_file", skill_path: "data-analysis", library_slug: @slug}
        }
      )

      assert_selector "a[href='#{href}']", text: "analyze.py"

      assert_equal ["New file", "Copy path", "Delete"], menu_labels
      assert_equal "scripts/analyze.py", menu_item("Copy path")["clipboard_text"]
      assert_equal "/#{@slug}/data-analysis?directory=scripts%2F&mode=new_file", menu_item("New file")["path"]
      assert_equal href, menu_item("Delete")["path"]
    end

    # ── Contract guards ──────────────────────────────────────────────────────

    test "a node without a library slug offers no move target and no delete" do
      render_node({type: :file, name: "orphan.md", path: "/somewhere", ref: {kind: "note"}})

      assert_selector "a[href='/somewhere']"
      assert_no_selector "div[data-draggable='true']", visible: :all
      assert_not_includes menu_labels, "Delete"
    end

    test "the context menu is absent when it is not enabled" do
      render_inline NodeComponent.new(
        node: {type: :file, name: "note.md", path: "/x", ref: {kind: "note", library_slug: @slug}},
        resolver: resolver
      )

      assert_nil page.first("div")["data-context-menu-items-value"]
    end
  end
end
