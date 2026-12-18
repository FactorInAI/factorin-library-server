require "test_helper"

# SkillMd is the manifest as a value: no folder, no row, just the string, so
# these cases need no skill folder to exercise the canonical form.
class SkillMdTest < ActiveSupport::TestCase
  test "reads name, description and body out of the frontmatter" do
    md = SkillMd.new("---\nname: my-skill\ndescription: Does things\n---\n# Body\n\ntext\n")

    assert_equal "my-skill", md.name
    assert_equal "Does things", md.description
    assert_equal "# Body\n\ntext", md.body
    assert md.valid?, md.errors.inspect
  end

  test "a manifest with no frontmatter is invalid and says so" do
    md = SkillMd.new("# Just a heading\n\nNo frontmatter here.")

    refute md.frontmatter?
    refute md.valid?
    assert_includes md.errors, "SKILL.md must start with YAML frontmatter"
    assert_includes md.errors, "SKILL.md frontmatter must contain 'name'"
    assert_includes md.errors, "SKILL.md frontmatter must contain 'description'"
  end

  test "a name that is not the folder's is a mismatch" do
    md = SkillMd.new("---\nname: tdd\ndescription: A skill\n---\n", expected_name: "test-driven-development")

    refute md.valid?
    assert_includes md.errors, "SKILL.md name 'tdd' does not match the skill folder 'test-driven-development'"
  end

  test "a name that is not kebab-case is refused" do
    md = SkillMd.new("---\nname: My Skill\ndescription: A skill\n---\n")

    refute md.valid?
    assert_includes md.errors, "SKILL.md name must be lowercase kebab-case (got: 'My Skill')"
    assert SkillMd.new("---\nname: my-skill-2\ndescription: A skill\n---\n").valid?
  end

  test "a description over the limit is refused" do
    md = SkillMd.new("---\nname: long\ndescription: #{"x" * 1025}\n---\n")

    refute md.valid?
    assert_includes md.errors, "Description must be 1024 characters or fewer"
  end

  test "normalize_name kebab-cases a human label" do
    assert_equal "my-cool-skill", SkillMd.normalize_name("My Cool Skill")
    assert_equal "a-b", SkillMd.normalize_name("--A__B--")
    assert_equal "", SkillMd.normalize_name("!!!")
  end

  test "build writes name first, then description, and drops the None license" do
    md = SkillMd.build(name: "tdd", description: "Test first", body: "# Body\n", license: "None",
      extra_frontmatter: {"name" => "ignored", "label" => "dropped", "version" => "1.0"})

    assert md.start_with?("---\nname: tdd\n"), md
    assert_includes md, "description: Test first"
    assert_includes md, "version: '1.0'"
    refute_includes md, "label"
    refute_includes md, "license"
    assert md.end_with?("---\n# Body\n"), md
  end

  test "canonicalize re-serializes into the editor's canonical form" do
    raw = <<~MD
      ---
      description: Wandering frontmatter
      name: tdd
      foo: bar
      ---
      # Body

      Some content.
    MD

    canonical = SkillMd.canonicalize(raw)

    # name is forced first, body is stripped, extra keys preserved
    assert canonical.start_with?("---\nname: tdd\n"), canonical
    assert_includes canonical, "foo: bar"
    assert_includes canonical, "description: Wandering frontmatter"
    assert_includes canonical, "---\n# Body"
  end

  test "canonicalize is a round trip: canonical in, the same bytes out" do
    raw = "---\ndescription: A skill\nname: my-skill\n---\n# Title\n"
    once = SkillMd.canonicalize(raw)
    twice = SkillMd.canonicalize(once)

    assert_equal once, twice
    assert_equal once, SkillMd.build(name: "my-skill", description: "A skill", body: "# Title")
    assert_equal "my-skill", SkillMd.new(once).name
    assert_equal "# Title", SkillMd.new(once).body
  end

  test "canonicalize can force the name to a given slug" do
    raw = "---\nname: tdd\ndescription: A skill\n---\n# Body\n"
    canonical = SkillMd.canonicalize(raw, name: "test-driven-development")

    assert_includes canonical, "name: test-driven-development"
    refute_includes canonical, "name: tdd"
  end

  test "canonicalize keeps an upstream license over the fallback, and uses the fallback otherwise" do
    upstream = SkillMd.canonicalize("---\nname: s\ndescription: d\nlicense: MIT\n---\n", fallback_license: "Apache-2.0")
    assert_includes upstream, "license: MIT"

    carried = SkillMd.canonicalize("---\nname: s\ndescription: d\n---\n", fallback_license: "Apache-2.0")
    assert_includes carried, "license: Apache-2.0"
  end

  # "Malformed" is what both parsers refuse: YAML first, then the lenient
  # line-by-line fallback that tolerates unquoted colons. A value YAML rejects
  # but that still reads as `key: rest-of-line` (say `name: [unclosed`) is
  # accepted as a string, so the fixture here has to break the line shape.
  test "canonicalize raises on malformed input so callers can keep the raw bytes" do
    assert_raises(ArgumentError) { SkillMd.canonicalize("---\nname: s\ndescription\n---\n") }
  end

  test "SkillMd has no ActiveRecord reference" do
    source = File.read(FactorinLibrary::Engine.root.join("app/domain/skill_md.rb"))
    refute_match(/ActiveRecord|Folder|ContentItem/, source)
  end

  test "canonicalize keeps an unquoted date as it was written" do
    canonical = SkillMd.canonicalize("---\nname: a\ndescription: b\nupdated: 2026-09-30\n---\nBody")

    assert_includes canonical, "updated: 2026-09-30\n"
  end
end
