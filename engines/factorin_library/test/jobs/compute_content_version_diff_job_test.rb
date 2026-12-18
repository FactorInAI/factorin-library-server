# frozen_string_literal: true

require "test_helper"

# Some writers destroy an item outright rather than archive it, so the version
# a diff was queued for can be gone by the time the job runs.
class ComputeContentVersionDiffJobTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Diffs", owner: @user)
    @note = create_note!(library: @library, name: "Diffed", user: @user).item
  end

  def write(body)
    ContentVersion.create!(
      content_item: @note,
      version_number: @note.next_version_number,
      schema_version: "1.0",
      source: "editor",
      user: @user,
      payload: {"body" => body}
    )
  end

  test "diffs a version against the one before it" do
    write("before")
    version = write("after")

    ComputeContentVersionDiffJob.perform_now(version.id)

    assert_includes version.reload.diff, "+after"
  end

  # A binary file uploaded as application/octet-stream reads as textual; its
  # NUL bytes must not reach the text column, where they would fail the job.
  test "saves a diff for an attachment whose bytes hold a NUL" do
    item = ContentItem.create!(library: @library, kind: "attachment", name: "blob.bin")
    pointer = ->(size, etag) {
      {"provider" => "local", "key" => "attachments/blob/#{etag}", "content_type" => "application/octet-stream",
       "byte_size" => size, "etag" => etag}
    }
    [pointer.call(4, "aaa"), pointer.call(7, "bbb")].each do |file|
      ContentVersion.create!(content_item: item, version_number: item.next_version_number, schema_version: "1.0",
        source: "editor", user: @user, payload: {"file" => file})
    end
    version = item.content_versions.order(:version_number).last

    FactorinLibrary.storage.stub(:get, "\x00\x01\x02\n".b) do
      ComputeContentVersionDiffJob.perform_now(version.id)
    end

    assert_includes version.reload.diff, "+byte_size: 7"
  end

  test "does nothing when the item was destroyed before the job ran" do
    version = write("after")
    @note.destroy!

    assert_nothing_raised { ComputeContentVersionDiffJob.perform_now(version.id) }
  end

  test "does nothing when the version was loaded but its item is already gone" do
    version = write("after")
    orphan = ContentVersion.find(version.id)
    orphan.content_item = nil
    ContentVersion.stub(:find_by, orphan) do
      assert_nothing_raised { ComputeContentVersionDiffJob.perform_now(version.id) }
    end
  end
end
