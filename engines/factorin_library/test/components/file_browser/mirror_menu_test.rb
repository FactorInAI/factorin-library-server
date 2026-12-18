# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # What the tree offers inside a git mirror.
  #
  # Through LibraryTreeComponent#decorated_tree, not a hand-built node hash:
  # the builder sets read_only and the node component honors it, and the
  # decoration between them rebuilds every folder from an explicit key list,
  # which can drop it — so the rule would reach the menu for files and for
  # nothing else. Both ends passing while the wire between them is cut is
  # precisely what a test on either end cannot see.
  class MirrorMenuTest < ViewComponent::TestCase
    WRITING = ["Delete", "New file", "New note", "New prompt", "New skill"].freeze

    setup do
      @user = create_user!("owner")
      @library = create_library!(name: "Mirror Orchard", owner: @user)
      @mirror = Folder.create!(library: @library, name: "zz-mirror")
      @mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/x",
        default_branch: "main", ref: "main")
      @sub = Folder.create!(library: @library, parent: @mirror, name: "zz-docs")
      @skill = Folder.create!(library: @library, parent: @mirror, name: "zz-skill", kind: "skill")
      sync = {user: @user, source: "git", from_git_sync: true}
      NoteManager.create!(library: @library, folder: @skill, name: "SKILL.md", body: "x", **sync)
      NoteManager.create!(library: @library, folder: @sub, name: "zz-Doc.md", body: "x", **sync)
      # A single-skill repository: the mirror and the skill are one folder.
      @skill_mirror = Folder.create!(library: @library, name: "zz-solo-skill", kind: "skill")
      @skill_mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/solo",
        default_branch: "main", ref: "main")
      NoteManager.create!(library: @library, folder: @skill_mirror, name: "SKILL.md", body: "x", **sync)
      @free = Folder.create!(library: @library, name: "zz-free")
      NoteManager.create!(library: @library, folder: @free, name: "zz-Mine.md", body: "x", user: @user)
    end

    def tree
      LibraryTreeComponent.new(library: @library, context_menu_enabled: true).decorated_tree
    end

    def find_node(node, name)
      return node if node[:name] == name

      Array(node[:children]).each do |child|
        found = find_node(child, name)
        return found if found
      end
      nil
    end

    def menu_for(name)
      node = find_node(tree, name)
      refute_nil node, "#{name} is not in the tree"
      render_inline NodeComponent.new(node: node, resolver: LibraryNodeResolver.new, context_menu_enabled: true, draggable: true)
      raw = page.first("div")["data-context-menu-items-value"]
      raw ? JSON.parse(raw) : []
    end

    # The menu keeps its shape everywhere. What changes inside a mirror is that
    # the writing entries are disabled and say why — a row that is simply gone
    # answers no question.
    ["zz-docs", "zz-skill"].each do |name|
      test "#{name} keeps its writing entries, disabled and explained" do
        items = menu_for(name)
        writing = items.select { WRITING.include?(it["label"]) }

        refute_empty writing, "#{name} offers no writing entry at all — it should offer them disabled"
        writing.each do |item|
          assert item["disabled"], "#{name}: #{item["label"]} is not disabled"
          assert item["disabled_reason"].present?, "#{name}: #{item["label"]} gives no reason"
        end
      end
    end

    # The mirror's own row is the person's: Delete is live. What lands in it
    # is the repository's: every New entry is disabled, and says why.
    test "the mirror itself can be deleted but takes nothing new" do
      items = menu_for("zz-mirror")
      delete_item = items.find { it["label"] == "Delete" }
      refute delete_item["disabled"], "the mirror's own Delete is live"

      making = items.select { it["label"].start_with?("New ") }
      refute_empty making
      making.each do |item|
        assert item["disabled"], "#{item["label"]} is offered on the mirror root"
        assert_equal NodeMenu.disabled_in_mirror, item["disabled_reason"]
      end
    end

    # A file's row is every viewer's, so its folder refuses for it: the menu
    # disables the item that `requires` a refusal (context_menu#createMenu).
    test "a file inside a mirror has its Delete refused by its folder, for the same reason" do
      delete_item = menu_for("zz-Doc.md").find { it["label"] == "Delete" }

      assert delete_item, "Delete is still listed"
      assert_equal "delete", delete_item["requires"]
      assert_equal({write: NodeMenu.disabled_in_mirror, delete: NodeMenu.disabled_in_mirror},
        find_node(tree, "zz-docs")[:file_refusals])
    end

    test "the same entries outside a mirror are live" do
      items = menu_for("zz-free")
      writing = items.select { WRITING.include?(it["label"]) }

      refute_empty writing
      writing.each { refute it["disabled"], "#{it["label"]} should be usable outside a mirror" }
    end

    # Reading entries are never disabled — they work perfectly well on a mirror.
    test "reading entries stay live inside a mirror" do
      reading = menu_for("zz-skill").reject { WRITING.include?(it["label"]) }

      refute_empty reading
      reading.each { refute it["disabled"], "#{it["label"]} reads; it should not be disabled" }
    end

    # Dragging is not an action that can be grayed out — a drag that cannot
    # land is the "hover-drop hellscape". So mirrored nodes are neither the
    # thing dragged nor the thing dropped onto. A file's row is every
    # viewer's and does not say: a row is lifted only by the list holding it
    # (droppable_controller), and a folder inside a mirror is no such list.
    test "nothing inside a mirror is draggable or a drop target" do
      %w[zz-docs zz-skill].each do |name|
        component = NodeComponent.new(node: find_node(tree, name), resolver: LibraryNodeResolver.new,
          context_menu_enabled: true, draggable: true)
        refute component.send(:draggable?), "#{name} is draggable"
        refute component.send(:droppable?), "#{name} accepts a drop"
      end
    end

    # The mirror itself moves — its row is the person's — and takes no drop. A
    # skill that IS the mirror is a mirror root like any other: its own mirror
    # flag is not an INHERITED one, which would read as a mirror standing
    # above it and leave the row read-only, so mirrored skills at a library's
    # root would not drag at all.
    ["zz-mirror", "zz-solo-skill"].each do |name|
      test "#{name} is draggable and not a drop target" do
        component = NodeComponent.new(node: find_node(tree, name), resolver: LibraryNodeResolver.new,
          context_menu_enabled: true, draggable: true)
        assert component.send(:draggable?), "#{name} cannot be dragged"
        refute component.send(:droppable?), "#{name} accepts a drop"
      end
    end

    # What is INSIDE a single-skill repository is still the repository's.
    test "the files of a skill that is itself the mirror stay read-only" do
      node = find_node(tree, "zz-solo-skill")
      manifest = node[:children].find { it[:name] == "SKILL.md" }

      refute_nil manifest
      assert_equal NodeMenu.disabled_in_mirror, node[:file_refusals][:write],
        "SKILL.md inside a mirrored skill is the repository's"
    end

    test "an ordinary folder is still a drop target" do
      component = NodeComponent.new(node: find_node(tree, "zz-free"), resolver: LibraryNodeResolver.new,
        context_menu_enabled: true, draggable: true)

      assert component.send(:droppable?)
    end

    # The badge, and the same wire the menu rule travels: builder → decoration
    # → node. A folder rebuilt key by key drops anything the list forgets.
    def badges_for(name)
      render_inline NodeComponent.new(node: find_node(tree, name), resolver: LibraryNodeResolver.new)
      page.all("span.inline-block").map(&:text)
    end

    test "the mirror wears the badge and the folders inside it do not" do
      assert_includes badges_for("zz-mirror"), "Read-only"

      refute_includes badges_for("zz-docs"), "Read-only"
      refute_includes badges_for("zz-free"), "Read-only"
      refute_includes badges_for("zz-Doc.md"), "Read-only"
    end

    # A skill inside a mirror is not itself the mirror: it says what it is and
    # the folder above it says where it came from.
    test "a skill inside a mirror keeps only its own badge" do
      badges = badges_for("zz-skill")

      assert_includes badges, "Skill"
      refute_includes badges, "Read-only"
    end

    # A single-skill repository is one folder being both, and says both.
    test "a skill that is itself the mirror wears both badges" do
      solo = Folder.create!(library: @library, name: "zz-solo", kind: "skill")
      solo.create_git_source!(source: "github", source_url: "https://github.com/acme/solo",
        default_branch: "main", ref: "main")
      NoteManager.create!(library: @library, folder: solo, name: "SKILL.md", body: "x",
        user: @user, source: "git", from_git_sync: true)

      assert_equal ["Skill", "Read-only"], badges_for("zz-solo")
    end

    # A mirror whose changes are saved to its repository says where an edit
    # goes, and nothing inside it wears a badge.
    test "a mirror the host writes back wears GitHub instead" do
      writer = Object.new
      def writer.writes?(_mirror) = true
      configured = FactorinLibrary.config.mirror_writer
      FactorinLibrary.config.mirror_writer = writer

      badges = badges_for("zz-mirror")
      assert_includes badges, "GitHub"
      refute_includes badges, "Read-only"
      refute_includes badges_for("zz-docs"), "GitHub"
    ensure
      FactorinLibrary.config.mirror_writer = configured
    end
  end
end
