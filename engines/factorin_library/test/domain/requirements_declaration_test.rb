# frozen_string_literal: true

require "test_helper"

class RequirementsDeclarationTest < ActiveSupport::TestCase
  GMAIL = "https://factorin.com/integrations/gmail"

  def declare(json, skill: false)
    RequirementsDeclaration.from_frontmatter({"metadata" => {RequirementsDeclaration::KEY => json}}, skill: skill)
  end

  test "a file with no declaration declares nothing" do
    declaration = RequirementsDeclaration.from_frontmatter({"name" => "x"})
    assert declaration.absent?
    assert_not declaration.unreadable?
    assert_empty declaration.integrations
  end

  test "parses integrations and skills" do
    declaration = declare(%({"version": 1, "integrations": [{"catalog": "#{GMAIL}"}, {"mcp": "https://mcp.example.com/sse"}], "skills": [{"path": "../normalize-mail/SKILL.md"}]}))
    assert declaration.valid?, declaration.errors.inspect
    assert_equal [GMAIL], declaration.catalog_refs
    assert_equal [{"mcp" => "https://mcp.example.com/sse"}], declaration.non_catalog_integrations
    assert_equal ["../normalize-mail/SKILL.md"], declaration.skill_paths
  end

  test "empty arrays mean no requirements" do
    declaration = declare(%({"version": 1, "integrations": [], "skills": []}))
    assert declaration.valid?
    assert_empty declaration.skill_paths
  end

  {
    "not JSON" => %({"version": 1,),
    "not an object" => %([1]),
    "wrong version" => %({"version": 2}),
    "string version" => %({"version": "1"}),
    "unknown field" => %({"version": 1, "operations": []}),
    "duplicate key" => %({"version": 1, "version": 1}),
    "duplicate reference" => %({"version": 1, "integrations": [{"catalog": "#{GMAIL}"}, {"catalog": "#{GMAIL}"}]}),
    "two locators" => %({"version": 1, "integrations": [{"catalog": "#{GMAIL}", "mcp": "https://x.example.com"}]}),
    "unknown locator" => %({"version": 1, "integrations": [{"key": "gmail"}]}),
    "bare catalog key" => %({"version": 1, "integrations": [{"catalog": "gmail"}]}),
    "http uri" => %({"version": 1, "integrations": [{"catalog": "http://factorin.com/integrations/gmail"}]}),
    "absolute skill path" => %({"version": 1, "skills": [{"path": "/x/SKILL.md"}]}),
    "backslash skill path" => %({"version": 1, "skills": [{"path": "..\\\\x\\\\SKILL.md"}]}),
    "path not naming SKILL.md" => %({"version": 1, "skills": [{"path": "../x/README.md"}]}),
    "duplicate skill path" => %({"version": 1, "skills": [{"path": "../x/SKILL.md"}, {"path": "../x/SKILL.md"}]}),
    "extra skill field" => %({"version": 1, "skills": [{"path": "../x/SKILL.md", "id": "1"}]}),
    "reference_for in a prompt" => %({"version": 1, "reference_for": [{"catalog": "#{GMAIL}"}]})
  }.each do |name, json|
    test "#{name} is invalid and kept as written" do
      declaration = declare(json)
      assert declaration.invalid?
      assert_equal json, declaration.raw
      assert declaration.errors.any?
    end
  end

  {
    "not JSON" => %({"version": 1,),
    "not an object" => %([1]),
    "wrong version" => %({"version": 2}),
    "duplicate key" => %({"version": 1, "version": 1})
  }.each do |name, json|
    test "#{name} is unreadable: nothing in it is used, and it is replaced only when removed" do
      declaration = declare(json)
      assert declaration.unreadable?
      assert_equal [RequirementsDeclaration::WHOLE], declaration.problems.map(&:key)
      assert_raises(ArgumentError) { declaration.rewrite(integrations: []) }
      assert_equal RequirementsDeclaration.build(integrations: [{"catalog" => GMAIL}]),
        declaration.rewrite(integrations: [{"catalog" => GMAIL}], remove: [RequirementsDeclaration::WHOLE])
    end
  end

  test "the well-formed entries are used and each other one is a problem" do
    declaration = declare(%({"version": 1, "owner": "me", "integrations": [{"catalog": "#{GMAIL}"}, {"key": "slack"}],
      "skills": [{"path": "/x/SKILL.md"}, {"path": "../a/SKILL.md"}]}))

    assert declaration.invalid?
    assert_not declaration.unreadable?
    assert_equal [GMAIL], declaration.catalog_refs
    assert_equal ["../a/SKILL.md"], declaration.skill_paths
    assert_equal ["field:owner", %(integrations:{"key":"slack"}), %(skills:{"path":"/x/SKILL.md"})], declaration.problems.map(&:key)
    assert_equal ["owner", "key slack", "/x/SKILL.md"], declaration.problems.map(&:label)
  end

  test "skills in a SKILL.md are a problem, and its integrations are still used" do
    declaration = declare(%({"version": 1, "integrations": [{"catalog": "#{GMAIL}"}], "skills": [{"path": "../a/SKILL.md"}]}), skill: true)

    assert_equal [GMAIL], declaration.catalog_refs
    assert_empty declaration.skill_paths
    assert_equal ["field:skills"], declaration.problems.map(&:key)
  end

  test "a rewrite keeps what was ignored, in order, until it is removed" do
    declaration = declare(%({"version": 1, "owner": "me", "skills": [{"path": "/x/SKILL.md"}, {"path": "../a/SKILL.md"}]}))

    kept = JSON.parse(declaration.rewrite(skills: ["../b/SKILL.md"]))
    assert_equal [{"path" => "/x/SKILL.md"}, {"path" => "../b/SKILL.md"}], kept["skills"]
    assert_equal "me", kept["owner"]

    removed = JSON.parse(declaration.rewrite(remove: declaration.problems.map(&:key)))
    assert_equal({"version" => 1, "skills" => [{"path" => "../a/SKILL.md"}]}, removed)
  end

  test "reference_for is allowed in a SKILL.md and is not a requirement" do
    declaration = declare(%({"version": 1, "reference_for": [{"catalog": "#{GMAIL}"}]}), skill: true)
    assert declaration.valid?
    assert_empty declaration.catalog_refs
    assert_equal [GMAIL], declaration.reference_for_catalog_refs
  end

  test "a skill naming itself is invalid" do
    assert declare(%({"version": 1, "skills": [{"path": "SKILL.md"}]}), skill: true).invalid?
  end

  test "build round-trips through parse" do
    text = RequirementsDeclaration.build(integrations: [{"catalog" => GMAIL}], skills: ["../a/SKILL.md"])
    declaration = RequirementsDeclaration.parse(text)
    assert declaration.valid?
    assert_equal [GMAIL], declaration.catalog_refs
    assert_equal ["../a/SKILL.md"], declaration.skill_paths
  end

  test "write_into keeps other metadata and drops an emptied metadata" do
    fm = {"name" => "x", "metadata" => {"other" => "y"}}
    written = RequirementsDeclaration.write_into(fm, "{}")
    assert_equal({"other" => "y", RequirementsDeclaration::KEY => "{}"}, written["metadata"])
    assert_equal({"name" => "x"}, RequirementsDeclaration.write_into({"name" => "x", "metadata" => {RequirementsDeclaration::KEY => "{}"}}, nil))
  end

  test "build drops a path or reference that appears twice" do
    text = RequirementsDeclaration.build(integrations: [{"catalog" => "https://factorin.com/integrations/a"}] * 2,
      skills: ["x/SKILL.md", "x/SKILL.md"])

    declaration = RequirementsDeclaration.parse(text)
    assert declaration.valid?, declaration.errors.inspect
    assert_equal ["x/SKILL.md"], declaration.skill_paths
  end
end
