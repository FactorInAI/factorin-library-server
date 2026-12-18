# frozen_string_literal: true

require "test_helper"

# The skill half of one rule: a file inside a skill belongs to the skill and
# gets no row of its own kind. NoteIndexerTest covers the note; this holds the
# other two file kinds to the same rule, and the skill's own row to its
# exemption. The mirror half is IndexRow.outside_mirrors.
class ContentIndexerBaseTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Indexing", owner: @user)
  end

  # A skill, data-analysis, with a scripts/ folder inside it. `kind: nil`
  # leaves the outer folder an ordinary one, to be made a skill once a file is
  # written: a version written inside a skill records the skill's own version,
  # which waits on RecordSkillVersionJob.
  def skill_with_scripts(kind: "skill")
    skill = create_folder!(library: @library, name: "data-analysis", kind: kind)
    [skill, create_folder!(library: @library, parent: skill, name: "scripts")]
  end

  test "a prompt inside a skill is not indexed as a library prompt" do
    skill, scripts = skill_with_scripts(kind: nil)
    item = ContentItem.create!(library: @library, folder: scripts, kind: "prompt", name: "helper.md")
    ContentVersion.create!(
      content_item: item, version_number: 1, payload: {"body" => "x"},
      schema_version: PromptSchemaV1::VERSION, source: "editor", user: @user
    )
    skill.update!(kind: "skill")

    assert_nil PromptIndexer.apply!(item.reload)
    refute PromptIndex.exists?(content_item_id: item.id)
  end

  test "an attachment inside a skill is not indexed as a library attachment" do
    _skill, scripts = skill_with_scripts
    bytes = "\x89PNG\r\n\x1A\n".b
    attachment = AttachmentManager.create!(
      library: @library, folder: scripts, name: "chart.png", user: @user,
      io: StringIO.new(bytes), byte_size: bytes.bytesize, content_type: "image/png", source: "editor"
    )

    refute AttachmentIndex.exists?(content_item_id: attachment.id)
  end

  # Moving a file in or out of a skill changes the skill's tree, which records
  # its version through RecordSkillVersionJob.
  test "moving a prompt into a skill takes it out of the index" do
    _skill, scripts = skill_with_scripts
    tasks = create_folder!(library: @library, name: "Tasks")
    prompt = PromptManager.create!(library: @library, folder: tasks, name: "Movable.md", user: @user, body: "x")
    assert PromptIndex.exists?(content_item_id: prompt.id)

    prompt.item.update!(folder: scripts)
    PromptIndexer.apply!(prompt.item)

    refute PromptIndex.exists?(content_item_id: prompt.id)
  end

  test "a skill's own row is never skipped, although a skill folder is in a skill" do
    skill_folder = create_skill!(library: @library, name: "data-analysis", user: @user)
    assert skill_folder.in_skill?

    assert SkillIndexer.apply!(skill_folder)
    assert SkillIndex.exists?(folder_id: skill_folder.id)
  end
end
