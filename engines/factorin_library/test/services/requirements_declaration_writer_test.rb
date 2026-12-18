# frozen_string_literal: true

require "test_helper"

# The pickers write the file; the rows follow from it. These are the skill
# paths every host resolves, and the integration references the writer only
# carries: which of those a host resolves is the host's to test.
class RequirementsDeclarationWriterTest < ActiveSupport::TestCase
  MCP = {"mcp" => "https://mcp.example.com"}.freeze

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Requirements", owner: @user)
  end

  test "writes relative skill paths into a prompt, as a new version" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    folder = create_folder!(library: @library, name: "Mail")
    item = make_prompt("Triage.md", folder: folder)

    assert_difference -> { item.content_versions.count }, 1 do
      RequirementsDeclarationWriter.write!(item, user: @user, skills: [skill])
    end

    assert_equal ["../normalize-mail/SKILL.md"], declared(item).skill_paths
    assert_equal [skill.id], item.required_skills.pluck(:id)
  end

  test "keeps what the pickers cannot show" do
    item = make_prompt("Triage.md", integrations: [MCP], skills: ["gone/SKILL.md"])

    RequirementsDeclarationWriter.write!(item, user: @user, integrations: [integration_reference], skills: [])

    declaration = declared(item)
    assert_equal [MCP, integration_reference], declaration.integrations
    assert_equal ["gone/SKILL.md"], declaration.skill_paths
  end

  test "writes into SKILL.md and keeps its other frontmatter" do
    skill = create_skill!(library: @library, name: "fetch-mail", description: "Fetches mail", user: @user)

    RequirementsDeclarationWriter.write!(skill, user: @user, integrations: [integration_reference])

    assert_equal "Fetches mail", Skill.facade_from(skill.reload).description
    assert_equal [integration_reference], declared(skill, skill: true).integrations
  end

  test "an unchanged choice writes no version" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"])

    assert_no_difference -> { item.content_versions.count } do
      RequirementsDeclarationWriter.write!(item, user: @user, skills: [skill])
    end
  end

  test "an emptied picker leaves an empty declaration" do
    create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", skills: ["normalize-mail/SKILL.md"])

    RequirementsDeclarationWriter.write!(item, user: @user, skills: [])

    assert declared(item).valid?
    assert_empty declared(item).skill_paths
    assert_empty item.required_skills
  end

  test "an unreadable declaration is never rewritten unless it is removed" do
    skill = create_skill!(library: @library, name: "normalize-mail", user: @user)
    item = make_prompt("Triage.md", declaration: "{\"version\": 3}")

    assert_raises(RequirementsDeclarationWriter::Unwritable) do
      RequirementsDeclarationWriter.write!(item, user: @user, skills: [skill])
    end
    assert_equal "{\"version\": 3}", declared(item).raw

    RequirementsDeclarationWriter.write!(item, user: @user, skills: [skill], remove: [RequirementsDeclaration::WHOLE])

    assert declared(item).valid?
    assert_equal [skill.id], item.required_skills.pluck(:id)
  end

  test "a missing skill path is removed by its key" do
    item = make_prompt("Triage.md", skills: ["gone/SKILL.md"])

    RequirementsDeclarationWriter.write!(item, user: @user, remove: [RequirementsProjector.read(item).issues.sole.key])

    assert_empty declared(item).skill_paths
    assert_empty item.content_requirements
  end

  test "a skills field in a SKILL.md is removed as a whole" do
    skill = create_skill!(library: @library, name: "fetch-mail", user: @user)
    text = RequirementsDeclaration.build(integrations: [MCP], skills: ["../x/SKILL.md"])
    frontmatter = RequirementsDeclaration.write_into(Skill.facade_from(skill).frontmatter, text)
    SkillManager.update!(skill_id: skill.id, user: @user, extra_frontmatter: frontmatter)

    RequirementsDeclarationWriter.write!(skill.reload, user: @user, remove: ["field:skills"])

    declaration = declared(skill, skill: true)
    assert declaration.valid?
    assert_equal [MCP], declaration.integrations
  end

  test "a skill in another library cannot be required" do
    other_library = create_library!(name: "Elsewhere", owner: @user)
    other = create_skill!(library: other_library, name: "elsewhere", user: @user)
    item = make_prompt("Triage.md")

    assert_raises(RequirementsDeclarationWriter::Unwritable) do
      RequirementsDeclarationWriter.write!(item, user: @user, skills: [other])
    end
  end

  test "a mirrored skill's requirements are its repository's" do
    skill = create_skill!(library: @library, name: "mirrored", user: @user)
    skill.create_git_source!(source: "github", source_url: "https://github.com/org/mirrored", default_branch: "main")

    assert_raises(RequirementsDeclarationWriter::Unwritable) do
      RequirementsDeclarationWriter.write!(skill.reload, user: @user, integrations: [integration_reference])
    end
  end

  test "a prompt's inline frontmatter moves out of its body" do
    create_skill!(library: @library, name: "x", user: @user)
    text = RequirementsDeclaration.build(integrations: [], skills: ["x/SKILL.md"]).delete("\n")
    body = "---\nmetadata:\n  #{RequirementsDeclaration::KEY}: '#{text}'\n---\nDo it."
    item = PromptManager.create!(library: @library, name: "Inline.md", user: @user, body: body).item
    assert_equal 1, item.required_skills.count

    RequirementsDeclarationWriter.write!(item.reload, user: @user, skills: [])

    assert_not_includes Prompt.facade_from(item.reload).payload["body"].to_s, RequirementsDeclaration::KEY
    assert_empty item.required_skills.reload
  end

  private

  def declared(owner, skill: false)
    RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(owner.reload), skill: skill)
  end

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration).item
  end
end
