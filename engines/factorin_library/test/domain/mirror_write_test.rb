# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A mirror whose changes a host writes to its repository
# (FactorinLibrary.config.mirror_writer): every write service hands its
# change to the host's writer through MirrorReadOnly.write, a surface offers
# what the writer will take, and nothing reaches a mirrored row any other
# way. The writer here stands in for a host's: it says which mirrors it
# writes, runs the change, and keeps what it was handed.
class MirrorWriteTest < ActiveSupport::TestCase
  class Refusal < StandardError; end

  class RecordingWriter
    attr_reader :writes
    attr_accessor :refuse

    def initialize
      @writes = []
    end

    def writes?(_mirror) = true

    def write(mirror, **written_by)
      result = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        result = yield
        raise Refusal, "the repository did not take it" if refuse
      end
      @writes << [mirror, written_by]
      result
    end
  end

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Mirrored", owner: @user)
    @mirror = Folder.create!(library: @library, name: "mirror")
    @sub = Folder.create!(library: @library, parent: @mirror, name: "docs")
    @note = NoteManager.create!(library: @library, folder: @sub, name: "README.md", body: "upstream",
      user: @user, source: "git", from_git_sync: true).item
    @mirror.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")
    @configured = FactorinLibrary.config.mirror_writer
    @writer = FactorinLibrary.config.mirror_writer = RecordingWriter.new
  end

  teardown { FactorinLibrary.config.mirror_writer = @configured }

  test "with no writer a mirror is read-only" do
    FactorinLibrary.config.mirror_writer = nil

    assert @note.read_only?
    assert @sub.read_only?
    assert @mirror.contents_read_only?
    assert ContentAccess.for(@user, @note).read_only?
    assert_raises(MirrorReadOnly::Error) { NoteManager.update!(item_id: @note.id, body: "local", user: @user) }
  end

  test "a mirror the host writes back is offered as editable" do
    assert_not @note.read_only?
    assert_not @sub.read_only?
    assert_not @mirror.contents_read_only?
    assert @note.rollbackable?
    assert ContentAccess.for(@user, @note).editable?
    assert ContentAccess.for(@user, @mirror).accepts_children?
    # What the tree is stays a fact, whoever writes it.
    assert @note.local_edits_forbidden?
    assert @mirror.contents_mirrored?
  end

  test "a file's write goes through the writer, with who it is by" do
    NoteManager.update!(item_id: @note.id, body: "local", user: @user, source: "editor", message: "Why")

    mirror, written_by = @writer.writes.sole
    assert_equal @mirror, mirror
    assert_equal({user: @user, source: "editor", attribution: nil, message: "Why"}, written_by)
    assert_equal "local", @note.reload.current_payload["body"].strip
  end

  test "creating, moving, archiving and rolling back each go through the writer" do
    created = NoteManager.create!(library: @library, folder: @sub, name: "New.md", body: "x", user: @user).item
    NoteManager.move_to_folder!(item_id: created.id, folder: @mirror, user: @user)
    ContentVersionImporter.call(content_item: @note, payload: {"body" => "local"}, user: @user)
    ContentItemRestorer.call(content_item: @note, target_version_number: 1, user: @user)
    NoteManager.archive!(item_id: created.id, user: @user)
    FolderManager.update!(folder_id: @sub.id, name: "handbook", user: @user)
    FolderManager.archive!(folder_id: @sub.id, user: @user)

    assert_equal 7, @writer.writes.size
    assert @writer.writes.all? { |mirror, _| mirror == @mirror }
    assert @sub.reload.is_archived?
  end

  test "a change the writer refuses is not kept" do
    @writer.refuse = true

    assert_raises(Refusal) { NoteManager.update!(item_id: @note.id, body: "local", user: @user) }
    assert_raises(Refusal) { NoteManager.archive!(item_id: @note.id, user: @user) }

    assert_equal "upstream", @note.reload.current_payload["body"].strip
    assert_not @note.is_archived?
  end

  test "a write that does not go through the writer is refused, written back or not" do
    assert_raises(MirrorReadOnly::Error) { MirrorReadOnly.assert_writable!(@note) }
    assert_raises(MirrorReadOnly::Error) { MirrorReadOnly.assert_accepts!(@sub) }
    assert_raises(MirrorReadOnly::Error) { MirrorReadOnly.assert_removable!(@sub) }
    assert_empty @writer.writes
  end

  test "a service called inside a write joins it" do
    MirrorReadOnly.write(into: @sub, user: @user) do
      NoteManager.update!(item_id: @note.id, body: "local", user: @user)
      NoteManager.create!(library: @library, folder: @sub, name: "New.md", body: "x", user: @user)
    end

    assert_equal 1, @writer.writes.size
  end

  test "the mirror's own row is the person's, and no change to the repository" do
    FolderManager.update!(folder_id: @mirror.id, name: "renamed", user: @user)
    FolderManager.archive!(folder_id: @mirror.id, user: @user)

    assert_empty @writer.writes
    assert @mirror.reload.is_archived?
  end

  test "the sync does not go through the writer" do
    NoteManager.update!(item_id: @note.id, body: "synced", user: nil, source: "git", from_git_sync: true)

    assert_empty @writer.writes
    assert_equal "synced", @note.reload.current_payload["body"].strip
  end

  test "an empty folder is refused under a mirror that is written back" do
    error = assert_raises(MirrorReadOnly::Error) do
      FolderManager.create!(library: @library, parent: @sub, name: "empty", user: @user)
    end

    assert_equal "Add a file to create a folder here.", error.message
    assert_empty @writer.writes
  end

  test "what a repository cannot hold stays refused, and says so" do
    error = assert_raises(MirrorReadOnly::Error) { ContentItemConverter.convert!(item_id: @note.id, to_kind: "prompt", user: @user) }

    assert_match(/cannot hold this change/, error.message)
    assert_equal "note", @note.reload.kind
  end

  test "a change that reaches two written-back mirrors is refused before either writer runs" do
    other = Folder.create!(library: @library, name: "other")
    other.create_git_source!(source: "github", source_url: "https://github.com/org/other", default_branch: "main")

    error = assert_raises(MirrorReadOnly::Error) { NoteManager.move_to_folder!(item_id: @note.id, folder: other, user: @user) }

    assert_match(/two repositories/, error.message)
    assert_empty @writer.writes
    assert_equal @sub.id, @note.reload.folder_id
  end

  test "a write a service could leave out joins a mirror's write only while its writer is at work" do
    assert_not MirrorReadOnly.joinable?(@note), "a writer of its own would keep the change when what it follows is refused"
    MirrorReadOnly.write(of: @note, user: @user) { assert MirrorReadOnly.joinable?(@note) }

    local = NoteManager.create!(library: @library, name: "Local.md", body: "here", user: @user).item
    assert MirrorReadOnly.joinable?(local)
  end

  test "a write under one mirror does not open a second inside it" do
    other = Folder.create!(library: @library, name: "other")
    other.create_git_source!(source: "github", source_url: "https://github.com/org/other", default_branch: "main")

    assert_raises(MirrorReadOnly::Error) do
      MirrorReadOnly.write(into: @sub, user: @user) do
        NoteManager.create!(library: @library, folder: other, name: "New.md", body: "x", user: @user)
      end
    end

    assert_empty @writer.writes
    assert_not other.content_items.exists?
  end

  test "a rollback of a file that reached a mirror with no writer open for it is refused" do
    ContentVersionImporter.call(content_item: @note, payload: {"body" => "local"}, user: @user)
    @writer.writes.clear

    # A file moved under the mirror after the write was begun: the write
    # opened no writer, since the file was not under one when it looked.
    MirrorReadOnly.stub(:write, ->(**, &change) { change.call }) do
      assert_raises(MirrorReadOnly::Error) { ContentItemRestorer.call(content_item: @note, target_version_number: 1, user: @user) }
    end

    assert_empty @writer.writes
    assert_equal "local", @note.reload.current_payload["body"].strip
  end

  test "a skill inside a mirror is not renamed here" do
    skill = SkillManager.create!(library: @library, folder: @sub, name: "helper", description: "Helps", user: @user,
      source: "git", from_git_sync: true)

    assert_raises(MirrorReadOnly::Error) { SkillManager.update!(skill_id: skill.id, name: "renamed", user: @user) }

    assert_equal "helper", Folder.find(skill.id).name
    assert_empty @writer.writes
  end

  test "a folder the tree no longer names is archived with the archived file it holds, not destroyed" do
    NoteManager.archive!(item_id: @note.id, user: @user)

    Dir.mktmpdir do |directory|
      File.binwrite(File.join(directory, "Other.md"), "something else\n")
      ContentTreeMaterializer.call(folder: @mirror, directory: directory, source: "git")
    end

    assert @sub.reload.is_archived?
    assert @note.reload.is_archived?
    assert_equal 1, @note.content_versions.count
  end

  test "a file archived under a written-back mirror does not hold its path against the repository" do
    NoteManager.archive!(item_id: @note.id, user: @user)

    Dir.mktmpdir do |directory|
      FileUtils.mkdir_p(File.join(directory, "docs"))
      File.binwrite(File.join(directory, "docs", "README.md"), "back again\n")
      result = ContentTreeMaterializer.call(folder: @mirror, directory: directory, source: "git")

      assert_equal ["docs/README.md"], result.created
      assert_empty result.errors
    end
  end
end
