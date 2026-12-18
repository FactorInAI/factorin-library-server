require "test_helper"

# The Skill facade over a skill folder and its SKILL.md. Every skill here is
# built with create_skill!, whose SKILL.md indexes the skill and records its
# version.
class SkillTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skill facades", owner: @user)
  end

  def skill!(name, **options)
    Skill.facade_from(create_skill!(library: @library, name: name, user: @user, **options))
  end

  test "should create skill with body content" do
    skill = skill!("test-skill", description: "A test skill", body: "# Test Skill\n\nThis is body content.")

    assert_includes skill.body, "# Test Skill"
    assert_includes skill.body, "This is body content."
  end

  test "should auto-generate tree structure" do
    skill = skill!("generated-skill", description: "Auto-generated tree")

    assert_kind_of Hash, skill.tree
    assert skill.tree.key?("SKILL.md")
    assert_not_nil skill.skill_md_content
  end

  # ── The flat file map ─────────────────────────────────────────────────────
  #
  # A skill's files are read one way: a flat {path => body} map off folder
  # rows. The nested #tree is a rearrangement of it rather than a second read,
  # and the API, the export, the directory picker and the MCP lookup all take
  # the flat one.

  # A support file that is not markdown is an attachment, as a skill's file
  # form writes one: in a folder of the skill's, made if it is not there.
  def support_file!(skill, directory, filename, body)
    parent = skill.folder.children.find_by(name: directory) ||
      create_folder!(library: @library, parent: skill.folder, name: directory)
    AttachmentManager.create!(library: @library, folder: parent, name: filename, user: @user,
      io: StringIO.new(body), byte_size: body.bytesize, source: "editor")
  end

  def skill_with_files
    skill = skill!("mapped-skill", description: "Files")
    support_file!(skill, "references", "example.yml", "key: value\n")
    support_file!(skill, "scripts", "run.py", "print('hi')\n")
    Skill.load(skill.id)
  end

  test "files are keyed by the path they have inside the skill" do
    files = skill_with_files.files

    assert_equal ["SKILL.md", "references/example.yml", "scripts/run.py"], files.keys
    assert_equal "key: value\n", files["references/example.yml"]
  end

  test "the nested tree says the same thing as the flat map" do
    skill = skill_with_files

    assert_equal "key: value\n", skill.tree.dig("references/", "example.yml")
    assert_equal "print('hi')\n", skill.scripts["run.py"]
    assert_equal({}, skill.assets)
  end

  test "directories come from folder rows, so an empty one still counts" do
    skill = skill!("mapped-skill", description: "Folders")
    %w[references scripts assets].each { create_folder!(library: @library, parent: skill.folder, name: it) }

    assert_equal ["assets/", "references/", "scripts/"], Skill.load(skill.id).directories
  end

  test "should expose frontmatter fields" do
    skill = skill!("frontmatter-test", description: "Testing frontmatter")

    assert_equal "frontmatter-test", skill.frontmatter["name"]
    assert_equal "Testing frontmatter", skill.frontmatter["description"]
  end

  test "should expose markdown body" do
    skill = skill!("body-test", description: "A description", body: "# Body Test\n\nBody content here.")

    assert_includes skill.body, "# Body Test"
    assert_includes skill.body, "Body content here."
  end

  test "should handle empty body" do
    skill = skill!("no-body", description: "Just a description", body: "")

    # Body should be empty or minimal
    assert_kind_of String, skill.body
  end

  test "should handle optional directories (when manually added to tree)" do
    # Note: These are currently not created with a skill, but the facade supports them
    # if they're manually added to the tree structure in the future
    skill = skill!("test-skill", description: "With directories")

    # Optional directories default to empty hashes
    assert_equal({}, skill.references)
    assert_equal({}, skill.assets)
    assert_equal({}, skill.scripts)
  end

  test "should expose underlying folder and SKILL.md item" do
    skill = skill!("item-test", description: "Testing item")

    assert_kind_of Folder, skill.folder
    assert skill.folder.skill?
    assert_equal "note", skill.skill_md_item.kind
    assert_equal "SKILL.md", skill.skill_md_item.name
  end

  test "should use its path for URL routing" do
    skill = skill!("routing-test", description: "Test routing")

    assert_equal "routing-test", skill.to_param
  end

  test "extract_index returns index data" do
    skill = skill!("index-test", description: "Test indexing")

    index_data = skill.extract_index

    assert_kind_of Hash, index_data
    assert_equal skill.id, index_data[:folder_id]
    assert_equal @library.id, index_data[:library_id]
    assert_equal "index-test", index_data[:name]
    assert_equal "Test indexing", index_data[:description]
  end

  test "should load skill by library scope and path" do
    created_skill = skill!("load-test", description: "Test loading")

    loaded_skill = Skill.load_by_scope!(library: @library, path: "load-test")

    assert_equal created_skill.id, loaded_skill.id
    assert_equal "load-test", loaded_skill.name
  end

  test "should raise on load with invalid path" do
    assert_raises(ActiveRecord::RecordNotFound) do
      Skill.load_by_scope!(library: @library, path: "nonexistent-skill")
    end
  end

  test "a colon is still rejected in the name of a kind whose filename mirrors it" do
    %w[prompt note].each do |kind|
      item = ContentItem.new(
        library: @library,
        kind: kind,
        name: "Define: Customer Persona.md"
      )

      assert_not item.valid?, "#{kind} names map to the library filename and must stay path-safe"
      assert_includes item.errors[:name], ContentItem::FORBIDDEN_NAME_MESSAGE
    end
  end
end
