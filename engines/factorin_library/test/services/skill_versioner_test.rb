# frozen_string_literal: true

require "test_helper"

# The whole-skill ledger: what a version pins, when one is appended, and
# rolling a skill back to one.
class SkillVersionerTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skills", owner: @user)
    @skill = SkillManager.create!(library: @library, name: "Ledger", description: "d", user: @user, body: "v1")
    @folder = @skill.folder
    # The hooks enqueue RecordSkillVersionJob; these tests call record! by hand.
    clear_enqueued_jobs
  end

  test "record! appends a version whose manifest pins every file in the subtree" do
    NoteManager.create!(library: @library, folder: @folder, name: "notes.md", body: "x", user: @user)

    version = SkillVersioner.record!(@folder, source: "editor", user: @user)

    assert_equal 1, version.version_number
    assert_equal %w[SKILL.md notes.md], version.paths
    assert_equal "editor", version.source
    assert_equal @user, version.user
    assert_equal SkillVersioner.checksum_for(version.manifest), version.checksum
  end

  test "record! is a no-op for an unchanged tree" do
    first = SkillVersioner.record!(@folder, source: "editor")
    again = SkillVersioner.record!(@folder, source: "api")

    assert_equal first, again
    assert_equal 1, @folder.skill_versions.count
  end

  test "record! bumps the number when any file changes" do
    SkillVersioner.record!(@folder, source: "editor")
    SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)

    version = SkillVersioner.record!(@folder, source: "editor")
    assert_equal 2, version.version_number
    assert_equal 2, @folder.skill_versions.count
  end

  test "record! restamps the head with a new commit when the tree is unchanged" do
    SkillVersioner.record!(@folder, source: "git", git_head_commit_sha: "a" * 40)
    head = SkillVersioner.record!(@folder, source: "git", git_head_commit_sha: "b" * 40)

    assert_equal 1, @folder.skill_versions.count
    assert_equal "b" * 40, head.reload.git_head_commit_sha
  end

  test "record! refuses a folder that is not a skill" do
    assert_raises(SkillVersioner::NotASkillError) do
      SkillVersioner.record!(create_folder!(library: @library, name: "Tasks"), source: "editor")
    end
  end

  test "rollback! restores every file, removes the ones added since, and records it" do
    v1 = SkillVersioner.record!(@folder, source: "editor")

    SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)
    NoteManager.create!(library: @library, folder: @folder, name: "extra.md", body: "later", user: @user)
    SkillVersioner.record!(@folder, source: "editor")

    restored = SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user)

    assert_equal 3, restored.version_number
    assert_equal "rollback", restored.source
    assert_equal v1.checksum, restored.checksum
    assert_equal ["SKILL.md"], restored.paths
    assert_nil @folder.content_items.active.find_by(name: "extra.md")
    assert_includes Skill.load(@folder.id).tree["SKILL.md"], "v1"
  end

  # A file the target did not have is archived, not destroyed: it and its
  # versions are kept, so the later skill version can be gone back to.
  test "rollback! keeps a file it removes, and a rollback forward brings it back" do
    SkillVersioner.record!(@folder, source: "editor")
    SkillFileManager.add_file!(skill_id: @folder.id, directory: "references/", filename: "table.yml", body: "high: 6", user: @user)
    extra = SkillFileManager.find_file(skill_id: @folder.id, path: "references/table.yml")
    v2 = SkillVersioner.record!(@folder, source: "editor")

    assert_no_difference -> { ContentItem.count } do
      SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user)
    end
    assert extra.reload.is_archived
    assert_equal [], @folder.children.active.to_a

    forward = SkillVersioner.rollback!(@folder, to_version_number: 2, user: @user)

    assert_equal v2.checksum, forward.checksum
    assert_equal "high: 6", SkillFileManager.find_file(skill_id: @folder.id, path: "references/table.yml").to_facade.text
  end

  # Removing a file is an archive, whatever asked for it: an Editor rolls a
  # skill back where only content changes, and not where a file would go.
  test "rollback! that removes a file is refused to an editor, with nothing changed" do
    editor = create_user!("editor")
    add_member!(@library, editor, role: "editor")
    SkillVersioner.record!(@folder, source: "editor")
    SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)
    SkillVersioner.record!(@folder, source: "editor")

    assert_equal 3, SkillVersioner.rollback!(@folder, to_version_number: 1, user: editor).version_number

    extra = NoteManager.create!(library: @library, folder: @folder, name: "extra.md", body: "later", user: @user).item
    SkillVersioner.record!(@folder, source: "editor")

    assert_raises(SecurityError) { SkillVersioner.rollback!(@folder, to_version_number: 2, user: editor) }
    refute extra.reload.is_archived
    assert_includes Skill.load(@folder.id).tree["SKILL.md"], "v1"
  end

  # Nothing is held while a rollback is worked out, so each write is held to
  # the version read then: a file written to in between stops it.
  test "rollback! is refused when one of its files is written to while it runs" do
    SkillVersioner.record!(@folder, source: "editor")
    SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)
    SkillVersioner.record!(@folder, source: "editor")
    place = SkillVersioner.method(:place!)
    written = false
    interleaved = lambda do |skill, item, user|
      SkillManager.update!(skill_id: skill.id, body: "v3", user: @user) unless written
      written = true
      place.call(skill, item, user)
    end

    error = SkillVersioner.stub(:place!, interleaved) do
      assert_raises(ContentItemRestorer::RollbackError) { SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user) }
    end

    assert_match(/changed while it was being rolled back/, error.message)
    assert_includes Skill.load(@folder.id).tree["SKILL.md"], "v2"
    assert_equal 2, @folder.reload.current_skill_version.version_number
  end

  test "rollback! refuses a file that has been moved out of the skill, and leaves it alone" do
    notes = NoteManager.create!(library: @library, folder: @folder, name: "notes.md", body: "in the skill", user: @user).item
    SkillVersioner.record!(@folder, source: "editor")
    NoteManager.move_to_folder!(item_id: notes.id, folder: nil, user: @user)
    NoteManager.update!(item_id: notes.id, user: @user, body: "its own file now")
    SkillVersioner.record!(@folder, source: "editor")

    error = assert_raises(ContentItemRestorer::RollbackError) do
      SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user)
    end

    assert_match(/moved out of/, error.message)
    assert_equal "its own file now\n", notes.reload.current_payload["body"]
    assert_equal 2, @folder.reload.current_skill_version.version_number
  end

  # The directory a removed file was in is archived with it, and a new one
  # may have taken its name: the file comes back at the same path, in the
  # directory that is there now.
  test "rollback! brings a file back into a directory that has taken its own one's name" do
    SkillFileManager.add_file!(skill_id: @folder.id, directory: "references/", filename: "old.yml", body: "old", user: @user)
    old = SkillFileManager.find_file(skill_id: @folder.id, path: "references/old.yml")
    SkillFileManager.add_file!(skill_id: @folder.id, directory: "references/", filename: "kept.yml", body: "kept", user: @user)
    kept = SkillFileManager.find_file(skill_id: @folder.id, path: "references/kept.yml")
    SkillFileManager.update_file!(skill_id: @folder.id, original_path: "references/kept.yml", directory: "", filename: "kept.yml", user: @user)
    SkillVersioner.record!(@folder, source: "editor")
    SkillFileManager.delete_directory!(skill_id: @folder.id, directory: "references/", user: @user)
    SkillFileManager.update_file!(skill_id: @folder.id, original_path: "kept.yml", directory: "references/", filename: "kept.yml", user: @user)
    SkillVersioner.record!(@folder, source: "editor")

    restored = SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user)

    assert_equal %w[SKILL.md references/kept.yml references/old.yml], restored.paths
    assert_equal kept.reload.folder_id, old.reload.folder_id
    assert_equal 1, @folder.children.active.count
  end

  test "rollback! brings back a file removed since, with the directory that held it" do
    SkillFileManager.add_file!(skill_id: @folder.id, directory: "references/", filename: "table.yml", body: "high: 6", user: @user)
    v1 = SkillVersioner.record!(@folder, source: "editor")
    SkillFileManager.delete_file!(skill_id: @folder.id, file_path: "references/table.yml", user: @user)
    assert_equal ["SKILL.md"], SkillVersioner.record!(@folder, source: "editor").paths

    restored = SkillVersioner.rollback!(@folder, to_version_number: 1, user: @user)

    assert_equal %w[SKILL.md references/table.yml], restored.paths
    assert_equal v1.checksum, restored.checksum
    assert SkillFileManager.find_file(skill_id: @folder.id, path: "references/table.yml")
    restored_rows = LibraryEvent.where(action: "restored", source: "rollback").map { (it.folder || it.content_item).name }
    assert_equal %w[references table.yml], restored_rows.sort
  end

  test "rollback! is refused under a mirror" do
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/ledger", default_branch: "main")
    SkillVersioner.record!(@folder.reload, source: "git")

    assert_raises(ContentItemRestorer::RollbackError) do
      SkillVersioner.rollback!(@folder, to_version_number: 1)
    end
  end

  test "rollback! to an unknown version raises RecordNotFound" do
    assert_raises(ActiveRecord::RecordNotFound) do
      SkillVersioner.rollback!(@folder, to_version_number: 99)
    end
  end

  test "checksum_for is content-addressed: order and ids do not matter" do
    a = {"b.md" => {"content_item_id" => "1", "version_number" => 1, "checksum" => "x"},
         "a.md" => {"content_item_id" => "2", "version_number" => 3, "checksum" => "y"}}
    b = {"a.md" => {"content_item_id" => "9", "version_number" => 1, "checksum" => "y"},
         "b.md" => {"content_item_id" => "8", "version_number" => 7, "checksum" => "x"}}
    assert_equal SkillVersioner.checksum_for(a), SkillVersioner.checksum_for(b)
  end
end
