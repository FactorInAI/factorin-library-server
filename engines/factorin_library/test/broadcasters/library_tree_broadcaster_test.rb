# frozen_string_literal: true

require "test_helper"

# Every open library tree kept current on the library's stream: a row
# replaced, a row removed, or the whole tree's frame reloaded. A failure never
# reaches the write it follows.
class LibraryTreeBroadcasterTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Broadcast Orchard", owner: @owner)
    @note = create_note!(library: @library, name: "Plan.md").item
    @prompt = create_prompt!(library: @library, name: "Draft a reply.md").item
  end

  def stream = [@library, "file_browser"]

  # ── broadcast_node_replace ──────────────────────────────────────────────────

  test "a replaced row goes to the item's library stream, once" do
    calls = stub_render_and_capture_replace_broadcasts do
      LibraryTreeBroadcaster.broadcast_node_replace(content_item: @note)
    end

    assert_equal [stream], calls.map { |c| c[:channel] }, "exactly one broadcast, to avoid a double-replace flicker"
  end

  # Every viewer's tree takes the same row, so none has to reload itself.
  test "a replaced row reloads no tree" do
    actions = []
    stub_render_and_capture_replace_broadcasts do
      actions = capture_action_broadcasts do
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: @note)
      end
    end

    assert_empty actions
  end

  test "a replaced row targets the row's own id" do
    calls = stub_render_and_capture_replace_broadcasts do
      LibraryTreeBroadcaster.broadcast_node_replace(content_item: @prompt)
    end

    assert_equal [FileBrowser::NodeComponent.dom_id_for(@prompt)], calls.map { |c| c[:target] }
  end

  # The row is drawn the way the tree draws it, so it is the same row: its
  # id, its link, its menu.
  test "the replaced row is the tree's own row" do
    calls = capture_replace_broadcasts do
      LibraryTreeBroadcaster.broadcast_node_replace(content_item: @note)
    end

    html = Nokogiri::HTML5.fragment(calls.first[:html])
    row = html.at_css("##{FileBrowser::NodeComponent.dom_id_for(@note)}")
    assert row, "the row carries the id it replaces"
    assert_equal "true", row["data-draggable"]
    assert row["data-context-menu-items-value"].present?
    link = html.at_css("a[href='#{LibraryPathBuilder.page_path("Plan.md", library: @library.slug)}']")
    assert link
    assert_equal "main_content", link["data-turbo-frame"]
  end

  # The row goes to every viewer's tree, a Viewer's and one inside a mirror
  # alike, so it says nothing about who is looking: its Delete is the folder's
  # to refuse (NodeComponent#file_refusals), and a drag is the folder's list
  # to allow (droppable_controller).
  test "a replaced row says nothing about who is looking, even inside a mirror" do
    mirror = create_folder!(library: @library, name: "mirror")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/x",
      default_branch: "main", ref: "main")
    inside = NoteManager.create!(library: @library, folder: mirror, name: "Doc.md", body: "x",
      user: @owner, source: "git", from_git_sync: true).item

    calls = capture_replace_broadcasts do
      LibraryTreeBroadcaster.broadcast_node_replace(content_item: inside)
    end

    row = Nokogiri::HTML5.fragment(calls.first[:html]).at_css("##{FileBrowser::NodeComponent.dom_id_for(inside)}")
    delete = JSON.parse(row["data-context-menu-items-value"]).find { it["label"] == "Delete" }
    assert_equal "delete", delete["requires"]
    assert_nil delete["disabled"]
  end

  # An attachment is a content item with an index of its own, so updating one
  # must not read as a missing index and remove the file from everybody's
  # sidebar.
  test "an attachment is replaced rather than removed" do
    attachment = create_attachment!(library: @library, user: @owner)

    remove_calls = []
    replace_calls = stub_render_and_capture_replace_broadcasts do
      Turbo::StreamsChannel.stub(:broadcast_remove_to, ->(ch, **kw) { remove_calls << {channel: ch, **kw} }) do
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: attachment.item)
      end
    end

    assert_empty remove_calls, "an attachment that still exists must not be removed from the tree"
    assert_equal [FileBrowser::NodeComponent.dom_id_for(attachment.item)], replace_calls.map { |c| c[:target] }
  end

  test "an item gone from the index is removed instead" do
    @note.index.destroy!

    replace_calls = []
    remove_calls = capture_remove_broadcasts do
      Turbo::StreamsChannel.stub(:broadcast_replace_to, ->(ch, **kw) { replace_calls << {channel: ch, **kw} }) do
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: @note)
      end
    end

    assert_empty replace_calls
    assert_equal [FileBrowser::NodeComponent.dom_id_for(@note)], remove_calls.map { |c| c[:target] }.uniq
  end

  # A file inside a skill is drawn as the skill's and has no row of its own
  # to replace, or to remove.
  test "a file inside a skill touches no row" do
    skill = create_skill!(library: @library, name: "deploy")
    manifest = skill.content_items.find_by(name: "SKILL.md")

    replace_calls = []
    remove_calls = capture_remove_broadcasts do
      Turbo::StreamsChannel.stub(:broadcast_replace_to, ->(ch, **kw) { replace_calls << {channel: ch, **kw} }) do
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: manifest)
      end
    end

    assert_empty replace_calls
    assert_empty remove_calls
  end

  test "a rendering error is swallowed" do
    FactorinLibrary::ApplicationController.stub(:render, proc { raise "render boom" }) do
      assert_nothing_raised do
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: @note)
      end
    end
  end

  # ── broadcast_node_remove ───────────────────────────────────────────────────

  test "a removed row goes to the library's stream, targeting its id" do
    calls = capture_remove_broadcasts do
      LibraryTreeBroadcaster.broadcast_node_remove(content_item: @prompt)
    end

    assert_equal [stream], calls.map { |c| c[:channel] }
    assert_equal [FileBrowser::NodeComponent.dom_id_for(@prompt)], calls.map { |c| c[:target] }
  end

  test "a remove error is swallowed" do
    Turbo::StreamsChannel.stub(:broadcast_remove_to, proc { raise "broadcast boom" }) do
      assert_nothing_raised do
        LibraryTreeBroadcaster.broadcast_node_remove(content_item: @note)
      end
    end
  end

  # ── broadcast_tree_refresh ──────────────────────────────────────────────────

  test "a refresh reloads the tree's frame on the library's stream" do
    calls = capture_action_broadcasts do
      LibraryTreeBroadcaster.broadcast_tree_refresh(library: @library)
    end

    assert_equal [{channel: stream, action: "reload_frame", target: "file_browser_nav"}], calls
  end

  test "no library, no refresh" do
    calls = capture_action_broadcasts do
      LibraryTreeBroadcaster.broadcast_tree_refresh(library: nil)
    end

    assert_empty calls
  end

  test "a refresh error is swallowed" do
    Turbo::StreamsChannel.stub(:broadcast_action_to, proc { raise "broadcast boom" }) do
      assert_nothing_raised do
        LibraryTreeBroadcaster.broadcast_tree_refresh(library: @library)
      end
    end
  end

  # ── What the shared write paths announce ────────────────────────────────────

  # The engine subscribes the broadcaster to LibraryChanges, so a host draws a
  # live tree by drawing the tree.
  test "a change to the tree's shape reloads every tree of the library" do
    calls = capture_action_broadcasts do
      LibraryChanges.tree_changed(library: @library)
    end

    assert_equal [stream], calls.select { |c| c[:target] == "file_browser_nav" }.map { |c| c[:channel] }
  end

  test "a file changed in place redraws its row, and one archived loses it" do
    replaced = stub_render_and_capture_replace_broadcasts do
      LibraryChanges.item_changed(content_item: @note)
    end
    removed = capture_remove_broadcasts do
      LibraryChanges.item_removed(content_item: @prompt)
    end

    assert_equal [FileBrowser::NodeComponent.dom_id_for(@note)], replaced.map { |c| c[:target] }
    assert_equal [FileBrowser::NodeComponent.dom_id_for(@prompt)], removed.map { |c| c[:target] }.uniq
  end

  private

  # Stubs the render with a placeholder (so stream and target tests spend no
  # time drawing the row) and captures every replace broadcast in the block.
  def stub_render_and_capture_replace_broadcasts(&)
    FactorinLibrary::ApplicationController.stub(:render, "<div>stub</div>") do
      capture_replace_broadcasts(&)
    end
  end

  def capture_replace_broadcasts
    calls = []
    Turbo::StreamsChannel.stub(:broadcast_replace_to, ->(ch, **kw) { calls << {channel: ch, **kw} }) { yield }
    calls
  end

  def capture_remove_broadcasts
    calls = []
    Turbo::StreamsChannel.stub(:broadcast_remove_to, ->(ch, **kw) { calls << {channel: ch, **kw} }) { yield }
    calls
  end

  def capture_action_broadcasts
    calls = []
    Turbo::StreamsChannel.stub(:broadcast_action_to, ->(ch, **kw) { calls << {channel: ch, **kw} }) { yield }
    calls
  end
end
