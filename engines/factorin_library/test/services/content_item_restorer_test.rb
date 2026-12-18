# frozen_string_literal: true

require "test_helper"

# Rolling one file back: a new version carrying an earlier one's payload.
class ContentItemRestorerTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Restorer", owner: @user)
  end

  test "rolls back a note by appending a new version with the target version's payload" do
    note = NoteManager.create!(library: @library, name: "Rollback Doc.md", body: "v1 body", user: @user)
    item = note.item

    NoteManager.update!(item_id: item.id, user: @user, body: "v2 body")
    NoteManager.update!(item_id: item.id, user: @user, body: "v3 body")

    assert_equal 3, item.reload.current_version.version_number
    target_v1 = item.versions.find_by!(version_number: 1)

    new_version = ContentItemRestorer.call(
      content_item: item,
      target_version_number: 1,
      user: @user
    )

    assert_equal 4, new_version.version_number
    assert_equal target_v1.payload, new_version.payload
    assert_equal target_v1.schema_version, new_version.schema_version
    assert_equal "rollback", new_version.source
    assert_equal target_v1.id, new_version.rollback_content_version_id
    assert_equal target_v1.version_number, new_version.rollback_version_number
    # Rollback provenance lives in its own columns; copy-origin columns stay clear
    # for an item that was never copied from an origin.
    assert_nil new_version.origin_content_item_id
    assert_nil new_version.origin_content_version_id
    assert_nil new_version.origin_version_number
    assert_equal @user, new_version.user
    assert_not_equal target_v1.created_at, new_version.created_at
    assert_equal new_version, item.reload.current_version
  end

  test "refuses roll back of a content item whose enclosing folder is a mirror" do
    folder = Folder.create!(library: @library, name: "git-folder")
    note = NoteManager.create!(library: @library, folder: folder, name: "Git Hosted.md", body: "v1", user: @user)
    item = note.item
    NoteManager.update!(item_id: item.id, user: @user, body: "v2")

    folder.build_or_find_git_source.update!(
      source: "github",
      source_url: "https://github.com/example/repo"
    )

    assert_raises(ContentItemRestorer::RollbackError) do
      ContentItemRestorer.call(content_item: item.reload, target_version_number: 1, user: @user)
    end
  end

  test "deep-dups the payload so further mutations to the target don't leak through" do
    note = NoteManager.create!(library: @library, name: "Deep Dup.md", body: "v1", user: @user)
    item = note.item
    NoteManager.update!(item_id: item.id, user: @user, body: "v2")

    new_version = ContentItemRestorer.call(content_item: item, target_version_number: 1, user: @user)

    assert_not_same item.versions.find_by!(version_number: 1).payload, new_version.payload
  end

  test "raises when target version does not exist" do
    note = NoteManager.create!(library: @library, name: "Missing Version.md", body: "v1", user: @user)
    item = note.item

    assert_raises(ContentItemRestorer::RollbackError) do
      ContentItemRestorer.call(content_item: item, target_version_number: 99, user: @user)
    end
  end

  test "raises when rolling back to the current version" do
    note = NoteManager.create!(library: @library, name: "Same Version.md", body: "v1", user: @user)
    item = note.item

    error = assert_raises(ContentItemRestorer::RollbackError) do
      ContentItemRestorer.call(content_item: item, target_version_number: 1, user: @user)
    end
    assert_match(/current version/, error.message)
  end

  test "rolls back a prompt" do
    prompt = PromptManager.create!(library: @library, name: "Rollback Prompt.md", body: "v1", user: @user)
    item = prompt.item
    PromptManager.update!(item_id: item.id, user: @user, body: "v2")

    new_version = ContentItemRestorer.call(content_item: item, target_version_number: 1, user: @user)

    assert_equal 3, new_version.version_number
    assert_equal "v1\n", new_version.payload["body"]
  end

  test "rolls back a skill's SKILL.md manifest" do
    skill = SkillManager.create!(library: @library, name: "rollback-skill", description: "desc", body: "v1 body", user: @user)
    item = skill.skill_md_item
    SkillManager.update!(skill_id: skill.id, user: @user, body: "v2 body")

    target = item.versions.find_by!(version_number: 1)
    new_version = ContentItemRestorer.call(content_item: item.reload, target_version_number: 1, user: @user)

    assert_equal target.payload, new_version.payload
  end

  test "rebuilds the index after rollback" do
    note = NoteManager.create!(library: @library, name: "Index Rebuild.md", body: "v1", user: @user)
    item = note.item
    NoteManager.update!(item_id: item.id, user: @user, name: "Renamed.md", body: "v2")

    ContentItemRestorer.call(content_item: item, target_version_number: 1, user: @user)

    index = NoteIndex.find_by(content_item: item)
    assert index.present?
  end
  # Archiving writes no version, so a base version read before it still
  # matches: the file is asked for as the rollback holds it.
  test "refuses a file archived since the caller read it" do
    item = NoteManager.create!(library: @library, name: "Gone.md", body: "v1 body", user: @user).item
    NoteManager.update!(item_id: item.id, user: @user, body: "v2 body")
    read = ContentItem.find(item.id)
    NoteManager.archive!(item_id: item.id, user: @user)

    assert_no_difference -> { item.content_versions.count } do
      error = assert_raises(ContentItemRestorer::RollbackError) do
        ContentItemRestorer.call(content_item: read, target_version_number: 1, user: @user, base_version: 2)
      end
      assert_match(/has been removed/, error.message)
    end
  end
end
