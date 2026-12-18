require "test_helper"

# This host writes no mirror back to its repository: nothing fills
# FactorinLibrary.config.mirror_writer, so everything under a mirror is
# read-only, on its pages and in its services alike.
class MirrorWritingTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Mirrored", owner: @user)
    @mirror = Folder.create!(library: @library, name: "mirror")
    @note = NoteManager.create!(library: @library, folder: @mirror, name: "README.md", body: "upstream",
      user: @user, source: "git", from_git_sync: true).item
    @mirror.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")
  end

  test "no writer is configured" do
    assert_nil FactorinLibrary.config.mirror_writer
    assert_not MirrorReadOnly.written_back?(@mirror)
  end

  test "a file under a mirror is read-only, and a write to it is refused" do
    assert @note.read_only?
    assert ContentAccess.for(@user, @note).read_only?
    assert_not ContentAccess.for(@user, @mirror).accepts_children?

    error = assert_raises(MirrorReadOnly::Error) do
      NoteManager.update!(item_id: @note.id, body: "local", user: @user)
    end

    assert_match(/read-only here/, error.message)
    assert_equal "upstream", @note.reload.current_payload["body"].strip
  end

  test "a mirror's source reads the ref it was given" do
    assert_equal "main", @mirror.git_source.sync_ref
  end
end
