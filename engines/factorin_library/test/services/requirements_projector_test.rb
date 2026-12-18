# frozen_string_literal: true

require "test_helper"

# A file's requirements are its frontmatter's: the rows are a projection the
# indexers rebuild on every save, whatever wrote the file. These are the skill
# references every host resolves; a skill here is a skill folder, which is all
# a path has to name. Integration references are the host's to resolve and
# to test.
class RequirementsProjectorTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Requirements", owner: @user)
  end

  test "a prompt saved with a declaration derives its skill rows" do
    skill = skill_folder!("normalize-mail")
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item

    assert_equal [skill.id], item.required_skills.pluck(:id)
    assert_equal ["normalize-mail/SKILL.md"], item.content_requirements.pluck(:reference)
    assert RequirementsProjector.read(item).resolved?
  end

  test "rows are rebuilt from the file alone" do
    skill_folder!("normalize-mail")
    stale = skill_folder!("stale-skill")
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item
    item.content_requirements.update_all(requirement_id: nil)
    item.content_requirements.create!(library: @library, requirement: stale, reference: "stale")

    RequirementsProjector.rebuild!(@library)

    assert_equal ["normalize-mail/SKILL.md"], item.content_requirements.reload.pluck(:reference)
    assert_equal 1, item.required_skills.count
  end

  # A skill created through its SKILL.md is indexed (SkillIndexer), which
  # resolves what was waiting on it.
  test "a path that names nothing yet is an unresolved row, resolved once the skill exists" do
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item
    assert_equal ["normalize-mail/SKILL.md"], unresolved(item)
    assert_match "no such skill", RequirementsProjector.read(item).diagnostics.join

    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)

    assert_empty unresolved(item)
    assert_equal [skill.id], item.required_skills.pluck(:id)
  end

  test "a path leaving the library root is ignored: no row, and it refuses nothing" do
    item = make_prompt("Triage.md", skills: ["../x/SKILL.md"]).item
    result = RequirementsProjector.read(item)

    assert_empty item.content_requirements
    assert result.resolved?
    assert_equal ["../x/SKILL.md is ignored: not allowed, reference to a file outside this library"], result.diagnostics
    assert_not result.issues.sole.blocking
  end

  test "an unreadable declaration keeps its rows and refuses a run" do
    skill = skill_folder!("normalize-mail")
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"]).item
    PromptManager.update!(item_id: item.id, user: @user, user_frontmatter: requirements_frontmatter(declaration: "{\"version\": 2}"))

    assert_equal [skill.id], item.required_skills.pluck(:id)
    result = RequirementsProjector.read(item.reload)
    assert result.unreadable?
    assert_not result.resolved?
    stored = Prompt.facade_from(item).payload["user_frontmatter"]
    assert_equal "{\"version\": 2}", stored.dig("metadata", RequirementsDeclaration::KEY)
  end

  private

  def unresolved(owner) = owner.content_requirements.unresolved.pluck(:reference)

  # A skill folder at the library root, with no SKILL.md: what a skill path
  # resolves against.
  def skill_folder!(name) = create_folder!(library: @library, name: name, kind: "skill")

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration)
  end
end
