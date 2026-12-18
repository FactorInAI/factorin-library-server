# frozen_string_literal: true

require "test_helper"

# A folder's path is stored in more places than one. The folder rows keep it so
# the tree can be walked; the index rows keep a copy so a listing can link to a
# file without loading it. Renaming rewrites both: forgetting the second would
# make every link under a renamed folder a 404 — the file moved, the listings
# still pointing at where it had been.
class FolderPathRewriteTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Path rewrites", owner: @user)
    @parent = Folder.create!(library: @library, name: "Old")
    @sub = Folder.create!(library: @library, parent: @parent, name: "Deep")
  end

  def note_at(folder, name)
    NoteManager.create!(library: @library, folder: folder, name: name, user: @user, body: "x")
  end

  def index_path_for(record)
    NoteIndex.find_by(content_item_id: record.id)&.path
  end

  test "renaming rewrites descendant folder paths" do
    @parent.update!(name: "New")

    assert_equal "New", @parent.reload.path
    assert_equal "New/Deep", @sub.reload.path
  end

  test "a note's own path follows its folder, because it is computed" do
    note = note_at(@sub, "A.md")

    @parent.update!(name: "New")

    assert_equal "New/Deep/A.md", note.item.reload.path
  end

  # The copy the listings read.
  test "the index copy is rewritten with it, at every depth" do
    here = note_at(@parent, "Here.md")
    deeper = note_at(@sub, "Deeper.md")

    @parent.update!(name: "New")

    assert_equal "New/Here.md", index_path_for(here)
    assert_equal "New/Deep/Deeper.md", index_path_for(deeper)
  end

  test "every kind's index is rewritten, not just notes" do
    prompt = PromptManager.create!(library: @library, folder: @sub, name: "P.md", user: @user, body: "x")

    @parent.update!(name: "New")

    assert_equal "New/Deep/P.md", PromptIndex.find_by(content_item_id: prompt.id).path
  end

  # The attachment's half of the case above: writing an attachment stores its
  # bytes.
  test "an attachment's index is rewritten too" do
    attachment = AttachmentManager.create!(
      library: @library, folder: @sub, name: "d.png", user: @user,
      io: StringIO.new("\x89PNG".b), byte_size: 4, content_type: "image/png"
    )

    @parent.update!(name: "New")

    assert_equal "New/Deep/d.png", AttachmentIndex.find_by(content_item_id: attachment.id).path
  end

  # A skill's own index row is the folder that moved, not something under it.
  test "a skill under a renamed folder keeps a usable path" do
    skill = create_skill!(library: @library, parent: @sub, name: "my-skill",
      description: "d", user: @user)

    @parent.update!(name: "New")

    assert_equal "New/Deep/my-skill", skill.reload.path
    assert_equal "New/Deep/my-skill", SkillIndex.find_by(folder_id: skill.id).path
  end

  # Moving is the same string swap by another name, and reaches the same rows.
  test "moving a folder rewrites the copies too" do
    note = note_at(@sub, "A.md")
    elsewhere = Folder.create!(library: @library, name: "Elsewhere")

    @sub.update!(parent: elsewhere)

    assert_equal "Elsewhere/Deep/A.md", note.item.reload.path
    assert_equal "Elsewhere/Deep/A.md", index_path_for(note)
  end

  # A sibling whose name merely starts with the same letters is not under it.
  test "a folder named like a prefix of the renamed one is left alone" do
    sibling = Folder.create!(library: @library, name: "Older")
    note = note_at(sibling, "Untouched.md")

    @parent.update!(name: "New")

    assert_equal "Older", sibling.reload.path
    assert_equal "Older/Untouched.md", index_path_for(note)
  end

  test "another library's identically named folder is untouched" do
    other = create_library!(name: "Other path library", owner: create_user!("other"))
    theirs = Folder.create!(library: other, name: "Old")

    @parent.update!(name: "New")

    assert_equal "Old", theirs.reload.path
  end
end
