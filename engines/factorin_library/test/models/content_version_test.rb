require "test_helper"

# ContentVersion: the async diff, the canonical body, coalescing per source
# and author, copy provenance carried forward, and the append-only guard.
#
# Run in every host on records it builds (FactorinLibrary::TestBuilders).
class ContentVersionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Content versions", owner: @owner)
    @prompt_item = create_prompt!(library: @library, name: "Prompt", user: @owner).item
    tasks = create_folder!(library: @library, name: "Tasks")
    @workspace_note_item = create_note!(library: @library, folder: tasks, name: "Task", user: @owner).item # a note living under a folder
    @note_item = create_note!(library: @library, name: "Note", user: @owner).item
  end

  def prompt_payload(body = "Test body content")
    {"body" => body, "input_schema" => {}, "output_schema" => {}}
  end

  def note_payload(body = "Note body")
    {"body" => body}
  end

  # ---------------------------------------------------------------------------
  # diff column populated on create
  # ---------------------------------------------------------------------------

  test "creating a prompt ContentVersion populates diff asynchronously" do
    version = perform_enqueued_jobs do
      ContentVersion.create!(
        content_item: @prompt_item,
        version_number: @prompt_item.next_version_number,
        payload: prompt_payload,
        schema_version: "1.0",
        source: "editor",
        user: @owner
      )
    end

    version.reload
    assert_not_nil version.diff
    assert_includes version.diff, @prompt_item.path
    assert_includes version.diff, "@@"
  end

  test "creating a note ContentVersion populates diff asynchronously" do
    version = perform_enqueued_jobs do
      ContentVersion.create!(
        content_item: @workspace_note_item,
        version_number: @workspace_note_item.next_version_number,
        payload: note_payload,
        schema_version: "1.0",
        source: "editor",
        user: @owner
      )
    end

    version.reload
    assert_not_nil version.diff
    assert_includes version.diff, @workspace_note_item.path
  end

  # ---------------------------------------------------------------------------
  # coalesce_or_create!
  # ---------------------------------------------------------------------------

  test "first drive save creates a new version" do
    assert_difference "@prompt_item.content_versions.count", 1 do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("first drive body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end
    assert_equal "drive", @prompt_item.current_version.source
  end

  test "second drive save within window updates version in place" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("first drive body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )
    version_number = @prompt_item.current_version.version_number

    assert_no_difference "@prompt_item.content_versions.count" do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("second drive body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end

    @prompt_item.reload
    assert_equal version_number, @prompt_item.current_version.version_number
    # Coalesced writes normalize the trailing newline, same as the create! path.
    assert_equal "second drive body\n", @prompt_item.current_version.payload["body"]
  end

  # ── Coalescing is per author ─────────────────────────────────────────────
  # A coalescing source's writes fold into the preceding version so one
  # author's rapid saves do not flood history. The fold is only ever into that
  # same author's version: another author's write is a version of its own, and
  # the earlier version keeps its own payload and author.

  def write_version(source:, body:, user: @owner)
    ContentVersion.coalesce_or_create!(
      item: @prompt_item, payload: prompt_payload(body), schema_version: PromptSchemaV1::VERSION,
      source: source, user: user
    )
  end

  test "an mcp write does not coalesce into another person's mcp version" do
    other = create_user!("other")
    first = write_version(source: "mcp", user: @owner, body: "first")
    second = write_version(source: "mcp", user: other, body: "second")

    assert_not_equal first.id, second.id
    assert_equal other.id, second.user_id
    assert_equal @owner.id, first.reload.user_id
  end

  test "coalesced drive save enforces a single trailing newline (bypasses callbacks via update_columns)" do
    # First drive save lands via create!, so its body is callback-normalized.
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("first drive body\n"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    # Second save coalesces via update_columns (no callbacks). A body with no
    # trailing newline must still be normalized to exactly one — this is the
    # drive's autosave path.
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("no trailing newline"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    @prompt_item.reload
    assert_equal "no trailing newline\n", @prompt_item.current_version.payload["body"]
  end

  test "creating a note version normalizes the trailing newline via callback" do
    version = ContentVersion.create!(
      content_item: @note_item,
      version_number: @note_item.next_version_number,
      payload: note_payload("doc body no newline"),
      schema_version: NoteSchemaV1::VERSION,
      source: "editor",
      user: @owner
    )

    assert_equal "doc body no newline\n", version.payload["body"]
  end

  test "coalesced drive save on a note enforces a single trailing newline" do
    ContentVersion.coalesce_or_create!(
      item: @note_item,
      payload: note_payload("first doc body\n"),
      schema_version: NoteSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    # Coalesces via update_columns (no callbacks) — must still normalize.
    ContentVersion.coalesce_or_create!(
      item: @note_item,
      payload: note_payload("doc no trailing newline"),
      schema_version: NoteSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    @note_item.reload
    assert_equal "doc no trailing newline\n", @note_item.current_version.payload["body"]
  end

  test "drive save after coalesce window creates a new version" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("first drive body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    # Window slides on each coalesce, so travel past the window from now
    travel_to(ContentVersion::COALESCE_WINDOW.from_now + 1.second) do
      assert_difference "@prompt_item.content_versions.count", 1 do
        ContentVersion.coalesce_or_create!(
          item: @prompt_item,
          payload: prompt_payload("second drive body"),
          schema_version: PromptSchemaV1::VERSION,
          source: "drive",
          user: @owner
        )
      end
    end
  end

  test "coalesce window slides — continuous saves stay in one version" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("save 1"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    # Two more saves within the window of each other
    travel_to(3.minutes.from_now) do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("save 2"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end

    # This save is >5 min from save 1 but <5 min from save 2 — should still coalesce
    travel_to(7.minutes.from_now) do
      assert_no_difference "@prompt_item.content_versions.count" do
        ContentVersion.coalesce_or_create!(
          item: @prompt_item,
          payload: prompt_payload("save 3"),
          schema_version: PromptSchemaV1::VERSION,
          source: "drive",
          user: @owner
        )
      end
    end
  end

  test "drive save after editor save creates a new version" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("editor body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "editor",
      user: @owner
    )

    assert_difference "@prompt_item.content_versions.count", 1 do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("drive body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end
  end

  test "coalesced version clears stale diff and re-enqueues computation" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("first drive body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )
    first_version = @prompt_item.current_version
    first_version.update_columns(diff: "stale diff content")

    perform_enqueued_jobs do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("second drive body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end

    first_version.reload
    assert_not_equal "stale diff content", first_version.diff
    assert_not_nil first_version.diff
  end

  test "no version created when payload unchanged" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("same body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    assert_no_difference "@prompt_item.content_versions.count" do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("same body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "drive",
        user: @owner
      )
    end
  end

  # ---------------------------------------------------------------------------
  # coalesce_or_create! — "mcp" never coalesces
  # ---------------------------------------------------------------------------
  #
  # A write from somebody's own AI app is a deliberate, complete change, so it
  # is a version of its own: rolled back alone, attributed to the app that made
  # it, and numbered apart from the write before it.

  def write_mcp(body, user: @owner, message: nil)
    ContentVersion.coalesce_or_create!(
      item: @prompt_item, payload: prompt_payload(body), schema_version: PromptSchemaV1::VERSION,
      source: "mcp", user: user, message: message
    )
  end

  test "first mcp save creates a new version" do
    assert_difference "@prompt_item.content_versions.count", 1 do
      write_mcp("first mcp body")
    end
    assert_equal "mcp", @prompt_item.current_version.source
  end

  test "a message longer than the limit is refused" do
    assert_raises(ActiveRecord::RecordInvalid) do
      write_mcp("body", message: "x" * (ContentVersion::MESSAGE_MAX_LENGTH + 1))
    end
  end

  test "mcp save after an editor save creates a new version (no same-source predecessor)" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("editor body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "editor",
      user: @owner
    )

    assert_difference "@prompt_item.content_versions.count", 1 do
      ContentVersion.coalesce_or_create!(
        item: @prompt_item,
        payload: prompt_payload("mcp body"),
        schema_version: PromptSchemaV1::VERSION,
        source: "mcp",
        user: @owner
      )
    end
  end

  # ---------------------------------------------------------------------------
  # coalesce_or_create! carries copy-origin provenance forward
  # ---------------------------------------------------------------------------

  # A copy as a copy leaves it: an item whose first version names the origin
  # item and version it was copied from. Answers the item and that version.
  def copied_prompt
    origin = create_prompt!(library: @library, name: "Origin", body: "Copy me", user: @owner).item
    origin_version = origin.current_version
    copy = ContentItem.create!(library: @library, kind: "prompt", name: "Copied")
    version = ContentVersion.create!(
      content_item: copy, version_number: 1, payload: prompt_payload("Copy me"),
      schema_version: PromptSchemaV1::VERSION, source: "copy_sync", user: @owner,
      origin_content_item: origin, origin_content_version: origin_version,
      origin_version_number: origin_version.version_number
    )
    [copy, version]
  end

  test "editing a copied item carries origin provenance onto the new version" do
    copied_item, origin = copied_prompt

    ContentVersion.coalesce_or_create!(
      item: copied_item,
      payload: prompt_payload("locally edited body"),
      schema_version: PromptSchemaV1::VERSION,
      source: "editor",
      user: @owner
    )

    new_version = copied_item.reload.current_version
    assert_operator new_version.version_number, :>, origin.version_number
    assert_equal origin.origin_content_item_id, new_version.origin_content_item_id
    assert_equal origin.origin_content_version_id, new_version.origin_content_version_id
    assert_equal origin.origin_version_number, new_version.origin_version_number
  end

  test "editing a non-copied item leaves origin columns nil" do
    ContentVersion.coalesce_or_create!(
      item: @prompt_item,
      payload: prompt_payload("just an edit"),
      schema_version: PromptSchemaV1::VERSION,
      source: "editor",
      user: @owner
    )

    new_version = @prompt_item.reload.current_version
    assert_nil new_version.origin_content_item_id
    assert_nil new_version.origin_content_version_id
    assert_nil new_version.origin_version_number
  end

  test "coalesced in-place drive save retains origin provenance" do
    copied_item, origin = copied_prompt

    ContentVersion.coalesce_or_create!(
      item: copied_item,
      payload: prompt_payload("drive save one"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )
    # Second drive save within the window folds into the same version.
    ContentVersion.coalesce_or_create!(
      item: copied_item,
      payload: prompt_payload("drive save two"),
      schema_version: PromptSchemaV1::VERSION,
      source: "drive",
      user: @owner
    )

    current = copied_item.reload.current_version
    assert_equal origin.origin_content_item_id, current.origin_content_item_id
    assert_equal origin.origin_version_number, current.origin_version_number
  end

  # ---------------------------------------------------------------------------
  # who wrote it: the user and the surface, and nothing else in the core
  # ---------------------------------------------------------------------------

  test "a version records its writer as its user and its source" do
    version = ContentVersion.coalesce_or_create!(
      item: @note_item, payload: note_payload("from an AI app"), schema_version: NoteSchemaV1::VERSION,
      source: "mcp", user: @owner
    )

    assert_equal ["mcp", @owner.id], [version.source, version.user_id]
    assert version.authored_by_ai?
    assert_equal "unaccepted", @note_item.reload.ai_status

    version.accept!(user: @owner)
    assert_nil @note_item.reload.ai_status
  end

  test "a person's write is not the AI's, and needs a user where the system's does not" do
    version = ContentVersion.coalesce_or_create!(
      item: @note_item, payload: note_payload("typed"), schema_version: NoteSchemaV1::VERSION,
      source: "editor", user: @owner
    )
    refute version.authored_by_ai?
    assert_nil @note_item.reload.ai_status

    anonymous = ContentVersion.new(content_item: @note_item, version_number: @note_item.next_version_number,
      payload: note_payload("nobody"), schema_version: NoteSchemaV1::VERSION, source: "editor")
    refute anonymous.valid?
    assert anonymous.errors.key?(:user_id)

    anonymous.source = "system"
    assert anonymous.valid?, anonymous.errors.full_messages.to_sentence
  end

  test "a write with no attribution folds into the same user's version" do
    first = ContentVersion.coalesce_or_create!(
      item: @note_item, payload: note_payload("one"), schema_version: NoteSchemaV1::VERSION,
      source: "drive", user: @owner, attribution: nil
    )
    second = ContentVersion.coalesce_or_create!(
      item: @note_item, payload: note_payload("two"), schema_version: NoteSchemaV1::VERSION,
      source: "drive", user: @owner
    )

    assert_equal first.id, second.id
  end

  # ---------------------------------------------------------------------------
  # prevent_update still enforced (regression guard)
  # ---------------------------------------------------------------------------

  test "updating a ContentVersion raises ReadOnlyRecord" do
    version = @prompt_item.current_version
    # Update checksum (no validation on it) so validations pass and before_update fires
    version.checksum = "different_checksum"
    assert_raises(ActiveRecord::ReadOnlyRecord) { version.save! }
  end
end
