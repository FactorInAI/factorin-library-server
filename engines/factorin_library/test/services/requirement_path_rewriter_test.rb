# frozen_string_literal: true

require "test_helper"

# Moving or renaming keeps every editable path to a skill resolving.
class RequirementPathRewriterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Requirements", owner: @user)
  end

  test "renaming a skill rewrites the paths that named it" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item

    SkillManager.update!(skill_id: skill.id, name: "tidy-mail", user: @user)

    assert_equal ["tidy-mail/SKILL.md"], paths(item)
    assert_empty item.content_requirements.unresolved
    assert_equal [skill.id], item.required_skills.pluck(:id)
  end

  test "moving a skill rewrites the paths that named it" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item
    tools = create_folder!(library: @library, name: "Tools")

    SkillManager.move_to_folder!(skill_id: skill.id, folder: tools)

    assert_equal ["Tools/normalize-mail/SKILL.md"], paths(item)
    assert_equal [skill.id], item.required_skills.pluck(:id)
  end

  test "moving a declaring prompt rewrites its own paths" do
    create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item
    inbox = create_folder!(library: @library, name: "Inbox")

    PromptManager.move_to_folder!(item_id: item.id, folder: inbox)

    assert_equal ["../normalize-mail/SKILL.md"], paths(item)
  end

  test "renaming a folder that holds the skill rewrites paths from outside it" do
    tools = create_folder!(library: @library, name: "Tools")
    create_skill!(library: @library, name: "normalize-mail", parent: tools, user: @user)
    item = make_prompt("Triage.md", skills: ["Tools/normalize-mail/SKILL.md"]).item

    FolderManager.update!(folder_id: tools.id, name: "Kit")

    assert_equal ["Kit/normalize-mail/SKILL.md"], paths(item)
  end

  test "a path that named nothing is left alone" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md", "gone/SKILL.md"]).item

    SkillManager.update!(skill_id: skill.id, name: "tidy-mail", user: @user)

    assert_equal ["tidy-mail/SKILL.md", "gone/SKILL.md"], paths(item)
  end

  test "a rewrite is written as the person who moved the skill" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item

    SkillManager.update!(skill_id: skill.id, name: "tidy-mail", user: @user)

    assert_equal @user, item.reload.current_version.user
  end

  private

  def paths(item)
    RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(item.reload), skill: false).skill_paths
  end

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration)
  end
end
