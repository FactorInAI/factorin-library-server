# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # What the tree offers a *file*, as opposed to a folder. An attachment is a
  # first-class kind and conversion is the deliberate way a file changes kind,
  # so this pins the browser's parity across kinds rather than the individual
  # menu entries.
  class ContentItemRowTest < ViewComponent::TestCase
    setup do
      @user = create_user!("owner")
      @library = create_library!(name: "Rows Orchard", owner: @user)
      @tasks = create_folder!(library: @library, name: "tasks")
      @note = create_note!(library: @library, name: "Test Note One.md")
      @prompt = create_prompt!(library: @library, name: "Test Prompt One.md")
      @skill = create_skill!(library: @library, name: "github-search")
    end

    def library_tree
      LibraryTreeComponent.new(library: @library, context_menu_enabled: true).decorated_tree
    end

    def row(node, **options) = NodeComponent.new(node: node, resolver: LibraryNodeResolver.new, **options)

    def find_node(tree, name)
      return tree if tree[:name] == name
      Array(tree[:children]).each do |child|
        found = find_node(child, name)
        return found if found
      end
      nil
    end

    def menu_for(node)
      render_inline row(node, context_menu_enabled: true, draggable: true)
      raw = page.first("div")["data-context-menu-items-value"]
      raw ? JSON.parse(raw) : []
    end

    def labels_for(node) = menu_for(node).map { |item| item["label"] }

    def create_attachment(name: "diagram.png")
      create_attachment!(library: @library, name: name, user: @user)
    end

    # -- Attachments ----------------------------------------------------------

    # An attachment is a file in the library, so the one place a person browses
    # can delete, move and link to it.
    test "an attachment offers download, both link forms and delete" do
      create_attachment
      node = find_node(library_tree, "diagram.png")
      assert node, "the attachment is in the tree"

      assert_equal ["Download", "Copy path", "Copy markdown link", "Copy wikilink", "Delete"], labels_for(node)
    end

    test "an attachment can be dragged into a folder like anything else" do
      create_attachment
      node = find_node(library_tree, "diagram.png")

      render_inline row(node, context_menu_enabled: true, draggable: true)
      assert_equal "true", page.first("div")["data-draggable"]
      assert_match %r{/diagram\.png\?mode=move}, page.first("div")["data-directory-path"]
    end

    # The DOM id is how LibraryTreeBroadcaster finds a node to replace. Without
    # one, an attachment could never be updated in place.
    test "an attachment node carries the id the broadcaster targets" do
      attachment = create_attachment
      node = find_node(library_tree, "diagram.png")

      render_inline row(node, context_menu_enabled: true)
      assert_equal NodeComponent.dom_id_for(attachment.item),
        page.first("div")["id"]
    end

    # -- Telling the kinds apart ---------------------------------------------
    #
    # A prompt and a note are both .md, and a skill is a folder. Kind decides
    # the editor and the requirement tables, so the one place a
    # person actually looks has to show the difference.

    def rendered(node)
      render_inline row(node, context_menu_enabled: true)
      page.native.to_html
    end

    # The kind's page: the file glyph in the kind's blue, which an extension
    # icon (an attachment's, a skill's support file's) never wears.
    def kind_page?(html)
      Nokogiri::HTML5.fragment(html).css("svg[data-icon='file'].text-info").any?
    end

    # Both are plain markdown files and both wear the same icon. What tells
    # them apart is a word, which is read rather than learned — and which keeps
    # a prompt looking like the file it is.
    test "a prompt is told from a note by a badge, not a different picture" do
      note = find_node(library_tree, @note.name)
      prompt = find_node(library_tree, @prompt.name)

      assert kind_page?(rendered(note))
      assert kind_page?(rendered(prompt))

      assert_includes rendered(prompt), "Prompt"
      refute_includes rendered(note), ">Prompt<"
    end

    test "a note needs no badge — markdown is a note unless it says otherwise" do
      assert_nil ContentItem.badge_for("note")
    end

    # The point of putting the note's doc in the sprite: adding a status mark
    # must change the badge and nothing else.
    test "a note's icon shares its canvas with every run marker" do
      boxes = %i[file file_check file_x].map do |name|
        Ui::IconComponent.glyph(name)[:view_box]
      end

      assert_equal 1, boxes.uniq.size,
        "a doc and a doc-with-a-mark must be drawn on the same canvas: #{boxes.inspect}"
      assert_equal "file", ContentItem.sprite_icon_for("note")
    end

    # An attachment keeps its extension-derived icon: its file type is the more
    # useful signal, and that is why ContentKind gives it no icon of its own.
    test "an attachment still shows what kind of file it is" do
      create_attachment
      node = find_node(library_tree, "diagram.png")

      assert_nil ContentItem.sprite_icon_for("attachment")
      assert_nil ContentItem.badge_for("attachment")
      refute kind_page?(rendered(node))
    end

    # A skill keeps the folder chevron, which is the affordance that opens it.
    # The badge is what says it is a skill.
    test "a skill folder is badged, and an ordinary folder is not" do
      skill = find_node(library_tree, @skill.name)
      plain = find_node(library_tree, @tasks.name)

      assert_includes rendered(skill), ">Skill<"
      refute_includes rendered(plain), ">Skill<"
      refute_includes rendered(skill), 'data-icon="toolbox"'
    end

    # A skill's files are all files. SKILL.md does not wear the note's blue
    # page, which would make the manifest look like the skill in a list of the
    # skill's own contents. Both belong to the folder: the blue is on its
    # chevron, and its page is where a skill is turned back into a folder.
    test "SKILL.md is a file like its siblings, and the blue is on the folder" do
      skill = find_node(library_tree, @skill.name)
      manifest = Array(skill[:children]).find { |c| c[:name] == "SKILL.md" }

      refute kind_page?(rendered(manifest))
      assert_includes rendered(skill), "text-info"
    end

    # -- Names, the way Obsidian shows them ----------------------------------

    def label_for(name)
      node = find_node(library_tree, name)
      row(node).display_label
    end

    test "a note and a prompt are shown without their extension" do
      assert_equal "Test Note One", label_for(@note.name)
      assert_equal "Test Prompt One", label_for(@prompt.name)
    end

    # An attachment's extension is the point — it is how you know what the file
    # is — so it keeps it.
    test "an attachment keeps its extension" do
      create_attachment

      assert_equal "diagram.png", label_for("diagram.png")
    end

    # A skill's files are the skill's, and SKILL.md is a filename people know.
    test "a skill file keeps its extension" do
      skill = find_node(library_tree, @skill.name)
      manifest = Array(skill[:children]).find { |c| c[:name] == "SKILL.md" }
      assert manifest, "the skill has a manifest"

      assert_equal "SKILL.md", row(manifest).display_label
    end

    # -- Conversion lives in the actions menu ---------------------------------
    #
    # Every Convert is in the item's actions dropdown
    # (Pages::OptionsMenuComponent), so there is one place to look rather
    # than two menus that each carry some of them.

    test "the tree menu offers no conversions at all" do
      create_attachment
      [@note.name,
        @prompt.name,
        "diagram.png"].each do |name|
        node = find_node(library_tree, name)
        assert_empty labels_for(node).grep(/^Convert/), "#{name} still offers Convert in the tree"
      end
    end

    test "a folder's menu is what you can start plus delete" do
      node = find_node(library_tree, @tasks.name)

      assert_empty labels_for(node).grep(/^Convert/)
      # No Rename: a folder's name is a field on its own page.
      assert_not_includes labels_for(node), "Rename"
      assert_includes labels_for(node), "Delete"
    end
  end
end
