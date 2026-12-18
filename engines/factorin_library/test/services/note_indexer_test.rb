# frozen_string_literal: true

require "test_helper"

class NoteIndexerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Note indexing", owner: @user)
  end

  def note_in(folder, name: "guide.md")
    item = ContentItem.create!(library: @library, folder: folder, kind: "note", name: name)
    ContentVersion.create!(
      content_item: item, version_number: 1, payload: {"body" => "x"},
      schema_version: NoteSchemaV1::VERSION, source: "editor", user: @user
    )
    item
  end

  # A skill, data-analysis, with a scripts/ folder inside it, its outer folder
  # made a skill only after the block has written its file: a version written
  # inside a skill records the skill's own version, which waits on
  # RecordSkillVersionJob. Answers what the block does.
  def in_skill
    skill = create_folder!(library: @library, name: "data-analysis")
    scripts = create_folder!(library: @library, parent: skill, name: "scripts")
    yield(skill, scripts).tap { skill.update!(kind: "skill") }
  end

  # A file inside a skill belongs to the skill. It is still a note — markdown
  # always is — but it is not one of the library's notes, so it stays out of the
  # index that /notes and note search read from.
  test "a note inside a skill is not indexed as a library note" do
    item = in_skill { |_skill, scripts| note_in(scripts) }.reload

    assert_nil NoteIndexer.apply!(item)
    refute NoteIndex.exists?(content_item_id: item.id)
  end

  test "a skill's own manifest is not indexed either" do
    item = in_skill { |skill, _scripts| note_in(skill, name: "MANIFEST_TEST.md") }.reload

    NoteIndexer.apply!(item)
    refute NoteIndex.exists?(content_item_id: item.id)
  end

  test "a note in the library proper is indexed as before" do
    item = note_in(create_folder!(library: @library, name: "Tasks"), name: "Real Note.md")

    NoteIndexer.apply!(item)
    assert NoteIndex.exists?(content_item_id: item.id)
  end

  # Moving a note into a skill has to remove the row it already had, or the
  # leak survives the move. The move changes the skill's tree, which records
  # its version through RecordSkillVersionJob.
  test "moving a note into a skill takes it out of the index" do
    item = note_in(create_folder!(library: @library, name: "Tasks"), name: "Real Note.md")
    NoteIndexer.apply!(item)
    assert NoteIndex.exists?(content_item_id: item.id)

    skill = create_folder!(library: @library, name: "data-analysis", kind: "skill")
    item.update!(folder: create_folder!(library: @library, parent: skill, name: "scripts"))
    NoteIndexer.apply!(item)

    refute NoteIndex.exists?(content_item_id: item.id)
  end
end
