require "test_helper"

# A skill's name is its identity for every installer, and the AgentSkills spec
# spells it lowercase kebab-case. The managers that write a skill normalize
# before writing; the model is what holds when `kind` is set directly.
class FolderSkillNameTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Skill names", owner: create_user!("owner"))
  end

  test "an ordinary folder may have any name" do
    folder = Folder.new(library: @library, name: "My Notes")
    assert folder.valid?, folder.errors.full_messages.inspect
  end

  test "a skill folder must be kebab-case" do
    folder = Folder.new(library: @library, kind: "skill", name: "My Skill")

    refute folder.valid?
    assert_includes folder.errors[:name], "must be lowercase kebab-case for a skill (got 'My Skill')"
  end

  test "a kebab-case skill folder is fine" do
    folder = Folder.new(library: @library, kind: "skill", name: "my-skill-2")
    assert folder.valid?, folder.errors.full_messages.inspect
  end

  test "turning a badly named folder into a skill is refused at the row" do
    folder = Folder.create!(library: @library, name: "Loose Name")

    assert_raises(ActiveRecord::RecordInvalid) { folder.update!(kind: "skill") }
  end

  test "the editor's skill directory rule lives on the model" do
    assert_nil Folder.skill_directory_segment_error("references")
    assert_nil Folder.skill_directory_segment_error("my dir_2")
    assert_match(/Invalid directory segment/, Folder.skill_directory_segment_error(".hidden"))
  end

  test "the editor's skill file name rule lives on the model" do
    assert_nil ContentItem.skill_file_name_error("diagram.png")
    assert_equal "Filename is required", ContentItem.skill_file_name_error("")
    assert_match(/file extension/, ContentItem.skill_file_name_error("LICENSE"))
    assert_equal "Consecutive dots are not allowed", ContentItem.skill_file_name_error("a..b.md")
  end
end
