require "test_helper"

# NoteManager, the write path every surface takes for a note. What a host
# redraws after a write is announced through LibraryChanges, so these listen
# there rather than to any host's broadcaster.
class NoteManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Notes", owner: @user)
  end

  # ── create! ─────────────────────────────────────────────────────────────────

  test "create! builds an library note with a version and index" do
    note = NoteManager.create!(library: @library, name: "Account Note.md", body: "Hello", user: @user)

    assert note.persisted?
    assert_equal "note", note.item.kind
    assert_equal @library, note.library
    assert_equal "Hello\n", note.body
    assert NoteIndex.exists?(content_item_id: note.id)
  end

  test "create! places the note in the given folder" do
    folder = Folder.create!(library: @library, name: "Some Folder")

    note = NoteManager.create!(library: @library, name: "Foldered Note.md", folder: folder, user: @user)

    assert_equal folder, note.folder
  end

  test "create! announces a tree change" do
    events = library_changes do
      NoteManager.create!(library: @library, name: "Broadcast Note.md", user: @user)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  # ── update! ─────────────────────────────────────────────────────────────────

  test "update! changes the body and re-reads it from the new version" do
    note = NoteManager.create!(library: @library, name: "Body Note.md", body: "old body", user: @user)

    NoteManager.update!(item_id: note.id, body: "new body", user: @user)

    assert_equal "new body\n", Note.load(note.id).body
  end

  test "update! body-only change announces the item changed in place" do
    note = NoteManager.create!(library: @library, name: "Replace Note.md", user: @user)

    events = library_changes do
      NoteManager.update!(item_id: note.id, body: "Updated body", user: @user)
    end

    item_changes = events.select { it[0] == "library.item_changed" }
    assert_equal 1, item_changes.size
    assert_empty events.select { it[0] == "library.tree_changed" }
    assert_equal note.id, item_changes.first[1][:content_item].id
  end

  test "update! renames the note and announces a tree change" do
    note = NoteManager.create!(library: @library, name: "Original Name.md", body: "body", user: @user)

    events = library_changes do
      NoteManager.update!(item_id: note.id, name: "Renamed Name.md", user: @user)
    end

    reloaded = Note.load(note.id)
    assert_equal "Renamed Name.md", reloaded.name
    assert_empty events.select { it[0] == "library.item_changed" }
    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  # ── archive! ────────────────────────────────────────────────────────────────

  # Archiving cleans up requirement rows through SubtreeArchiver.
  test "archive! flags the note and its index row and drops both from the active scope" do
    note = NoteManager.create!(library: @library, name: "Archive Note.md", user: @user)
    assert NoteIndex.active.exists?(content_item_id: note.id)

    NoteManager.archive!(item_id: note.id)

    refute NoteIndex.active.exists?(content_item_id: note.id)
    assert NoteIndex.find_by(content_item_id: note.id).is_archived
    assert ContentItem.find(note.id).is_archived
  end

  # ── move_to_folder! ─────────────────────────────────────────────────────────

  # A move rewrites a prompt's relative skill paths (RequirementPathRewriter).
  test "move_to_folder! announces a tree change when the folder changes" do
    note = NoteManager.create!(library: @library, name: "Move Note.md", user: @user)
    folder = Folder.create!(library: @library, name: "Target Folder")

    events = library_changes do
      NoteManager.move_to_folder!(item_id: note.id, folder: folder)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
    assert_equal folder, Note.load(note.id).folder
  end

  # ── license ─────────────────────────────────────────────────────────────────

  test "a note has no license of its own and inherits its folder's" do
    folder = Folder.create!(library: @library, name: "licensed-notes", license: "MIT")
    inside = NoteManager.create!(library: @library, name: "Inside.md", user: @user, folder: folder)
    outside = NoteManager.create!(library: @library, name: "Outside.md", user: @user)

    refute inside.item.current_payload.key?("license")
    assert_equal "MIT", Note.load(inside.id).license
    assert_equal "None", Note.load(outside.id).license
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
