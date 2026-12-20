# frozen_string_literal: true

require "test_helper"

# An open activity feed told to load again, by whatever the shared write paths
# announce. It says nothing of what changed, and a failure never reaches the
# write it follows.
class LibraryActivityBroadcasterTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Broadcast Orchard", owner: @owner)
    @note = create_note!(library: @library, name: "Plan.md").item
  end

  def reloads
    calls = []
    Turbo::StreamsChannel.stub(:broadcast_action_to, ->(channel, **options) { calls << {channel: channel, **options} }) { yield }
    calls.select { it[:target] == "library_activity" }
  end

  test "each change the write paths announce reloads the library's feed once" do
    expected = [{channel: [@library, "activity"], action: "reload_frame", target: "library_activity"}]

    assert_equal expected, reloads { LibraryChanges.tree_changed(library: @library) }
    assert_equal expected, reloads { LibraryChanges.item_changed(content_item: @note) }
    assert_equal expected, reloads { LibraryChanges.item_removed(content_item: @note) }
  end

  test "a write by an AI app reloads it" do
    assert_not_empty reloads { NoteManager.update!(item_id: @note.id, user: @owner, body: "New", source: "mcp") }
  end

  test "a broadcast error is swallowed" do
    Turbo::StreamsChannel.stub(:broadcast_action_to, proc { raise "broadcast boom" }) do
      assert_nothing_raised { LibraryActivityBroadcaster.broadcast_refresh(library: @library) }
    end
  end
end
