# frozen_string_literal: true

require "test_helper"

# A body's links, projected into content_links on every save and kept true as
# what they name comes and goes.
class LinkProjectorTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Linking", owner: @user)
    @notes = create_folder!(library: @library, name: "Notes")
  end

  def note(name, body = "Body", folder: nil) = create_note!(library: @library, folder: folder, name: name, body: body, user: @user).content_item

  def targets(item) = item.outgoing_links.reload.order(:reference).pluck(:reference, :target_item_id, :target_folder_id)

  test "a saved note's links name what they resolve to, and a broken one names nothing" do
    plan = note("Plan.md", folder: @notes)
    skill = create_skill!(library: @library, name: "tidy-mail", user: @user)
    index = note("Index.md", "[plan](Notes/Plan.md), [[tidy-mail/SKILL.md]] and [[Nowhere]]")

    assert_equal [["Notes/Plan.md", plan.id, nil], ["Nowhere", nil, nil], ["tidy-mail/SKILL.md", nil, skill.id]], targets(index)
  end

  test "a link written twice is one row, and an edit that drops it drops the row" do
    note("Plan.md", folder: @notes)
    index = note("Index.md", "[a](Notes/Plan.md) and [b](Notes/Plan.md)")
    assert_equal 1, index.outgoing_links.count

    NoteManager.update!(item_id: index.id, body: "no links now", user: @user)

    assert_empty targets(index)
  end

  test "a file created where a broken link points mends it" do
    index = note("Index.md", "[[Later]]")
    assert_predicate index.outgoing_links.first, :broken?

    later = note("Later.md")

    assert_equal later.id, index.outgoing_links.reload.first.target_item_id
  end

  test "archiving the target breaks the link, and the archived file's own links go" do
    plan = note("Plan.md", "[[Index]]", folder: @notes)
    index = note("Index.md", "[plan](Notes/Plan.md)")

    NoteManager.archive!(item_id: plan.id, user: @user)

    assert_predicate index.outgoing_links.reload.first, :broken?
    assert_empty ContentLink.where(source_id: plan.id)
  end

  test "archiving a folder breaks the links into it" do
    note("Plan.md", folder: @notes)
    index = note("Index.md", "[plan](Notes/Plan.md)")

    FolderManager.archive!(folder_id: @notes.id, user: @user)

    assert_predicate index.outgoing_links.reload.first, :broken?
  end

  test "rebuild! reproduces the table from the files" do
    plan = note("Plan.md", folder: @notes)
    index = note("Index.md", "[plan](Notes/Plan.md) [[Nowhere]]")
    expected = targets(index)
    ContentLink.where(library_id: @library.id).delete_all

    LinkProjector.rebuild!(@library)

    assert_equal expected, targets(index)
    assert_equal [index.id], ContentLink.to(plan).pluck(:source_id)
  end

  test "an attachment writes no links, and a prompt does" do
    prompt = create_prompt!(library: @library, name: "Ask.md", body: "Read [[Plan]] first", user: @user).content_item

    assert_equal ["Plan"], prompt.outgoing_links.pluck(:reference)
  end

  test "a file of the same name created beside a link takes it, as a rebuild would" do
    a = create_folder!(library: @library, name: "A")
    b = create_folder!(library: @library, name: "B")
    far = note("Plan.md", folder: a)
    index = note("Index.md", "[[Plan]]", folder: b)
    assert_equal far.id, index.outgoing_links.reload.first.target_item_id

    near = note("Plan.md", folder: b)

    assert_equal near.id, index.outgoing_links.reload.first.target_item_id
    live = targets(index)
    LinkProjector.rebuild!(@library)
    assert_equal live, targets(index)
  end

  test "a skill of the same name created beside a link takes it, as a rebuild would" do
    a = create_folder!(library: @library, name: "A")
    b = create_folder!(library: @library, name: "B")
    far = SkillManager.create!(library: @library, folder: a, name: "tidy", description: "Tidies", user: @user)
    index = note("Index.md", "[[tidy]]", folder: b)
    assert_equal far.folder.id, index.outgoing_links.reload.first.target_folder_id

    near = SkillManager.create!(library: @library, folder: b, name: "tidy", description: "Tidies", user: @user)

    assert_equal near.folder.id, index.outgoing_links.reload.first.target_folder_id
    live = targets(index)
    LinkProjector.rebuild!(@library)
    assert_equal live, targets(index)
  end

  test "archiving one of two files of a name mends a link to the other" do
    a = create_folder!(library: @library, name: "A")
    b = create_folder!(library: @library, name: "B")
    kept = note("Plan.md", folder: a)
    gone = note("Plan.md", folder: b)
    index = note("Index.md", "[[Plan]]")
    assert_predicate index.outgoing_links.reload.first, :broken?

    NoteManager.archive!(item_id: gone.id, user: @user)

    assert_equal kept.id, index.outgoing_links.reload.first.target_item_id
  end

  test "a link to a SKILL.md names the skill once its folder is one, and the file again once it is not" do
    folder = create_folder!(library: @library, name: "tidy")
    manifest = note("SKILL.md", "---\nname: tidy\ndescription: Tidies things\n---\nSteps.", folder: folder)
    index = note("Index.md", "[[tidy/SKILL.md]]")
    assert_equal [["tidy/SKILL.md", manifest.id, nil]], targets(index)

    FolderManager.convert_to_skill!(folder_id: folder.id, user: @user)
    assert_equal [["tidy/SKILL.md", nil, folder.id]], targets(index)

    FolderManager.convert_to_folder!(folder_id: folder.id, user: @user)
    assert_equal [["tidy/SKILL.md", manifest.id, nil]], targets(index)
  end

  test "a reference too long for an index entry is still a link" do
    index = note("Index.md", "[far](Notes/#{SecureRandom.alphanumeric(8000)}.md)")

    assert_predicate index.outgoing_links.reload.sole, :broken?
  end
end
