require "test_helper"

class SkillSchemaV1Test < ActiveSupport::TestCase
  def valid_skill_md
    <<~MD
      ---
      name: add-title-header
      description: Adds a title header to markdown documents
      ---

      # Add Title Header

      This skill adds a title header to markdown documents.
    MD
  end

  def valid_tree
    {
      "SKILL.md" => valid_skill_md
    }
  end

  def valid_payload
    {
      "tree" => valid_tree,
      "spec_version" => "agent-skills@1"
    }
  end

  # Payload validation tests
  test "validates a minimal valid payload" do
    assert SkillSchemaV1.validate!(valid_payload)
  end

  test "validates payload with optional directories" do
    tree = valid_tree.merge(
      "references/" => {"example.md" => "# Example"},
      "assets/" => {"template.json" => "{}"},
      "scripts/" => {"init.sh" => "#!/bin/bash\necho hello"}
    )
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    assert SkillSchemaV1.validate!(payload)
  end

  test "validates nested directory structures" do
    tree = valid_tree.merge(
      "references/" => {
        "examples/" => {
          "basic.md" => "# Basic Example",
          "advanced.md" => "# Advanced Example"
        },
        "readme.md" => "# References"
      }
    )
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    assert SkillSchemaV1.validate!(payload)
  end

  test "rejects payload without tree" do
    payload = {"spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/Missing tree/, error.message)
  end

  test "rejects payload without spec_version" do
    payload = {"tree" => valid_tree}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/Missing spec_version/, error.message)
  end

  test "rejects payload missing SKILL.md" do
    tree = {"references/" => {"example.md" => "# Example"}}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/Missing required file: SKILL.md/, error.message)
  end

  test "rejects non-hash payload" do
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!("invalid") }
    assert_match(/Payload must be a Hash/, error.message)
  end

  test "rejects file with non-string content" do
    tree = {"SKILL.md" => valid_skill_md, "bad.txt" => 123}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/File 'bad.txt' must contain a String/, error.message)
  end

  test "rejects directory with non-hash content" do
    tree = {"SKILL.md" => valid_skill_md, "references/" => "not a hash"}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/Directory 'references\/' must contain a Hash/, error.message)
  end

  # SKILL.md validation tests
  test "rejects empty SKILL.md" do
    tree = {"SKILL.md" => ""}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/SKILL.md cannot be empty/, error.message)
  end

  test "rejects SKILL.md without frontmatter" do
    tree = {"SKILL.md" => "# Just a heading\n\nNo frontmatter here."}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/SKILL.md must contain YAML frontmatter/, error.message)
  end

  test "rejects SKILL.md without name in frontmatter" do
    tree = {"SKILL.md" => "---\ndescription: Test\n---\n\nContent"}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/frontmatter must contain 'name'/, error.message)
  end

  test "rejects SKILL.md without description in frontmatter" do
    tree = {"SKILL.md" => "---\nname: test-skill\n---\n\nContent"}
    payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
    error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
    assert_match(/frontmatter must contain 'description'/, error.message)
  end

  # Name format validation tests
  test "accepts valid kebab-case names" do
    valid_names = %w[add-title-header my-skill skill123 a-b-c test]
    valid_names.each do |name|
      tree = {"SKILL.md" => "---\nname: #{name}\ndescription: Test\n---\n\nContent"}
      payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
      assert SkillSchemaV1.validate!(payload), "Expected '#{name}' to be valid"
    end
  end

  test "rejects invalid name formats" do
    invalid_names = ["Add-Title", "add_title", "ADD-TITLE", "add--title", "-add", "add-", "add title"]
    invalid_names.each do |name|
      tree = {"SKILL.md" => "---\nname: #{name}\ndescription: Test\n---\n\nContent"}
      payload = {"tree" => tree, "spec_version" => "agent-skills@1"}
      error = assert_raises(ArgumentError) { SkillSchemaV1.validate!(payload) }
      assert_match(/lowercase kebab-case/, error.message, "Expected '#{name}' to be rejected")
    end
  end

  # parse_skill_md tests
  test "parse_skill_md extracts frontmatter and body" do
    result = SkillSchemaV1.parse_skill_md(valid_skill_md)

    assert_equal "add-title-header", result[:frontmatter]["name"]
    assert_equal "Adds a title header to markdown documents", result[:frontmatter]["description"]
    assert_includes result[:body], "# Add Title Header"
  end

  test "parse_skill_md handles content without frontmatter" do
    content = "# Just a heading\n\nNo frontmatter here."
    result = SkillSchemaV1.parse_skill_md(content)

    assert_empty result[:frontmatter]
    assert_equal content.strip, result[:body]
  end

  test "parse_skill_md rejects non-string input" do
    error = assert_raises(ArgumentError) { SkillSchemaV1.parse_skill_md(123) }
    assert_match(/content must be a string/, error.message)
  end

  # extract_name tests
  test "extract_name returns the name from frontmatter" do
    name = SkillSchemaV1.extract_name(valid_skill_md)
    assert_equal "add-title-header", name
  end

  test "extract_name raises on missing name" do
    content = "---\ndescription: Test\n---\n\nContent"
    error = assert_raises(ArgumentError) { SkillSchemaV1.extract_name(content) }
    assert_match(/'name'/, error.message)
  end

  test "extract_name raises on missing description" do
    content = "---\nname: test-skill\n---\n\nContent"
    error = assert_raises(ArgumentError) { SkillSchemaV1.extract_name(content) }
    assert_match(/'description'/, error.message)
  end

  test "extract_name validates name format" do
    content = "---\nname: Invalid_Name\ndescription: Test\n---\n\nContent"
    error = assert_raises(ArgumentError) { SkillSchemaV1.extract_name(content) }
    assert_match(/lowercase kebab-case/, error.message)
  end

  test "parse_frontmatter_leniently returns nil for a line that is not valid text" do
    broken = "name: x\ndescription: \xff\n".dup.force_encoding("UTF-8")

    result = :unset
    assert_nothing_raised { result = SkillSchemaV1.send(:parse_frontmatter_leniently, broken) }
    assert_nil result
  end

  # A multi-line single-quoted value with a bare apostrophe in it, as a model
  # wrote one: neither YAML nor the line-by-line fallback can read it.
  test "parse_skill_md_safely reads an unparseable manifest as no frontmatter and its prose" do
    parsed = SkillSchemaV1.parse_skill_md_safely("---\nname: pull-quote\ndescription: 'Render a pull-quote image: quote over a plate, with\n  the headshot. Optional --style tweet renders Jon's card instead.'\n---\n# Pull quote\n\nTurns a quote into an image.\n")

    assert_equal({}, parsed[:frontmatter])
    assert_equal "# Pull quote\n\nTurns a quote into an image.", parsed[:body]
    assert_match(/Invalid YAML frontmatter/, parsed[:error])
  end

  test "parse_skill_md_safely has no error for a readable manifest" do
    parsed = SkillSchemaV1.parse_skill_md_safely("---\nname: a\ndescription: b\n---\nBody")

    assert_equal({"name" => "a", "description" => "b"}, parsed[:frontmatter])
    assert_equal "Body", parsed[:body]
    assert_nil parsed[:error]
  end

  # A publisher's `updated:` stamp is a Date to YAML; refusing to build one
  # would fail a whole git sync at indexing.
  test "parse_skill_md reads an unquoted date in the frontmatter" do
    parsed = SkillSchemaV1.parse_skill_md("---\nname: a\ndescription: b\nupdated: 2026-09-30\n---\nBody")

    assert_equal Date.new(2026, 9, 30), parsed[:frontmatter]["updated"]
  end

  test "parse_skill_md says YAML it will not build is invalid frontmatter, as it does a syntax error" do
    content = "---\nname: &n a\ndescription: *n\n---\nBody"

    error = assert_raises(ArgumentError) { SkillSchemaV1.parse_skill_md(content) }
    assert_match(/Invalid YAML frontmatter/, error.message)
    assert_match(/Invalid YAML frontmatter/, SkillSchemaV1.parse_skill_md_safely(content)[:error])
  end
end
