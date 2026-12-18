# frozen_string_literal: true

require "test_helper"

# A use of a prompt needs its prompt's skills, and the integrations the prompt
# and each of its skills declare. These are the skills and the refusals every
# host reads; which integration references a host resolves is the host's to
# test.
class RequirementsClosureTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Requirements", owner: @user)
  end

  test "takes the prompt's skills" do
    skill = create_skill!(library: @library, name: "fetch-mail", user: @user)
    item = make_prompt("Run.md", skills: ["fetch-mail/SKILL.md"]).item

    closure = RequirementsClosure.new(prompt_item: item)

    assert closure.ok?, closure.problems.inspect
    assert_equal [skill.id], closure.skills.map(&:id)
  end

  test "a picked skill is taken beside the prompt's, once each" do
    declared = create_skill!(library: @library, name: "fetch-mail", user: @user)
    picked = create_skill!(library: @library, name: "send-mail", user: @user)
    item = make_prompt("Run.md", skills: ["fetch-mail/SKILL.md"]).item

    closure = RequirementsClosure.new(prompt_item: item, skills: [picked, declared])

    assert closure.ok?, closure.problems.inspect
    assert_equal [declared.id, picked.id], closure.skills.map(&:id)
  end

  test "an unresolved path is named" do
    item = make_prompt("Run.md", skills: ["gone/SKILL.md"]).item

    closure = RequirementsClosure.new(prompt_item: item)

    assert_equal ["Run.md requires gone/SKILL.md: not found, no such skill in this library"], closure.problems
  end

  test "an invalid declaration refuses" do
    item = make_prompt("Run.md", declaration: "{\"version\": 2}").item

    assert_match "Run.md: The requirement declaration", RequirementsClosure.new(prompt_item: item).problems.join
  end

  private

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration)
  end
end
