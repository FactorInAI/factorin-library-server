# frozen_string_literal: true

require "test_helper"

# PromptManager, the write path every surface takes for a prompt. What a host
# redraws after a write is announced through LibraryChanges, so these listen
# there rather than to any host's broadcaster.
class PromptManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Prompts", owner: @user)
  end

  # ── create! ─────────────────────────────────────────────────────────────────

  test "create! announces a tree change for the library" do
    events = library_changes do
      PromptManager.create!(library: @library, name: "Account Prompt.md", user: @user)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  test "create! places the prompt in the given folder" do
    folder = Folder.create!(library: @library, name: "Some Folder")

    prompt = PromptManager.create!(library: @library, name: "Foldered Prompt.md", folder: folder, user: @user)

    assert_equal folder, prompt.folder
  end

  test "create! creates a ContentItem and PromptIndex" do
    prompt = PromptManager.create!(library: @library, name: "Indexed Prompt.md", user: @user)
    assert_equal "prompt", prompt.item.kind
    assert_not_nil PromptIndex.find_by(content_item_id: prompt.id)
  end

  # ── update! — item changed vs tree changed ───────────────────────────────────

  test "update! body-only change announces the item changed in place" do
    prompt = PromptManager.create!(library: @library, name: "Body Prompt.md", user: @user)

    events = library_changes do
      PromptManager.update!(item_id: prompt.id, body: "Updated body", user: @user)
    end

    item_changes = events.select { it[0] == "library.item_changed" }
    assert_equal 1, item_changes.size
    assert_empty events.select { it[0] == "library.tree_changed" }
    assert_equal prompt.id, item_changes.first[1][:content_item].id
  end

  test "update! rename announces a tree change" do
    prompt = PromptManager.create!(library: @library, name: "Original Prompt.md", user: @user)

    events = library_changes do
      PromptManager.update!(item_id: prompt.id, name: "Renamed Prompt.md", user: @user)
    end

    assert_empty events.select { it[0] == "library.item_changed" }
    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
    assert_equal "Renamed Prompt.md", Prompt.load(prompt.id).name
  end

  # ── archive! ────────────────────────────────────────────────────────────────

  # Archiving cleans up requirement rows through SubtreeArchiver.
  test "archive! announces the item removed" do
    prompt = PromptManager.create!(library: @library, name: "Archive Prompt.md", user: @user)
    item = prompt.item

    events = library_changes do
      PromptManager.archive!(item_id: item.id)
    end

    removals = events.select { it[0] == "library.item_removed" }
    assert_equal 1, removals.size
    assert_equal item.id, removals.first[1][:content_item].id
  end

  # ── move_to_folder! ─────────────────────────────────────────────────────────

  # A move rewrites a prompt's relative skill paths (RequirementPathRewriter).
  test "move_to_folder! announces a tree change when the folder changes" do
    prompt = PromptManager.create!(library: @library, name: "Move Prompt.md", user: @user)
    folder = Folder.create!(library: @library, name: "Target Folder")

    events = library_changes do
      PromptManager.move_to_folder!(item_id: prompt.id, folder: folder)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
    assert_equal folder, Prompt.load(prompt.id).folder
  end

  # ── license ─────────────────────────────────────────────────────────────────

  test "a prompt has no license of its own and inherits its folder's" do
    folder = Folder.create!(library: @library, name: "licensed-prompts", license: "MIT")
    inside = PromptManager.create!(library: @library, name: "Inside.md", user: @user, folder: folder)
    outside = PromptManager.create!(library: @library, name: "Outside.md", user: @user)

    refute inside.item.current_payload.key?("license")
    assert_equal "MIT", Prompt.load(inside.id).license
    assert_equal "None", Prompt.load(outside.id).license
  end

  private

  # The LibraryChanges events published while the block runs, as
  # [name, payload] pairs.
  def library_changes(&block)
    events = []
    callback = ->(name, _started, _finished, _id, payload) { events << [name, payload] }
    ActiveSupport::Notifications.subscribed(callback, /\Alibrary\./, &block)
    events
  end
end
