# frozen_string_literal: true

require "test_helper"

# The requirement rows a prompt's declaration projects to, on skills: the
# requirement every host resolves. Integrations are a host's to resolve and
# to test.
class ContentRequirementTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Requirements", owner: create_user!("owner"))
    @data_analysis = create_folder!(library: @library, name: "data-analysis", kind: "skill")
    @github_search = create_folder!(library: @library, name: "github-search", kind: "skill")
    @prompt = create_prompt!(library: @library, name: "Plan").item
  end

  test "a reference appears once per declaring file" do
    row = require_skill(@data_analysis)
    duplicate = row.dup

    assert_not duplicate.valid?
    assert_includes duplicate.errors[:reference], "has already been taken"
  end

  test "deleting a required skill leaves the row unresolved" do
    row = require_skill(@data_analysis)

    @data_analysis.destroy!

    assert_nil row.reload.requirement_id
    assert_includes ContentRequirement.unresolved, row
    assert_equal "data-analysis/SKILL.md", row.reference
  end

  test "deleting the declaring file takes its rows" do
    require_skill(@data_analysis)
    require_skill(@github_search)

    assert_difference -> { ContentRequirement.where(content: @prompt).count }, -2 do
      @prompt.destroy!
    end
  end

  test "the declaring file reads its required skills through the rows" do
    require_skill(@data_analysis)
    require_skill(@github_search)

    assert_equal [@data_analysis, @github_search].sort_by(&:id), @prompt.required_skills.sort_by(&:id)
  end

  private

  # A row as RequirementsProjector writes one for a skill path in the prompt's
  # declaration: the prompt and the skills both sit at the library root.
  def require_skill(skill)
    ContentRequirement.create!(library: @library, content: @prompt, requirement: skill,
      reference: "#{skill.name}/SKILL.md")
  end
end
