# frozen_string_literal: true

require "test_helper"
require "zip"

# A prompt or skill exports with everything it requires, and its paths are
# rewritten for the bundle. An integration reference travels as the file
# wrote it, whether or not the host knows what it names.
class DependencyBundleExporterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Bundle origin", owner: @user)
  end

  test "a prompt exports with its skills, paths rewritten" do
    tools = create_folder!(library: @library, name: "Tools")
    create_skill!(library: @library, name: "fetch-mail", parent: tools, integrations: [integration_reference])
    create_skill!(library: @library, name: "normalize-mail")
    prompts = create_folder!(library: @library, name: "Prompts")
    item = make_prompt("Run.md", folder: prompts, skills: ["../normalize-mail/SKILL.md", "../Tools/fetch-mail/SKILL.md"]).content_item

    result = DependencyBundleExporter.call(root: item, user: @user)
    files = unzip(result.zip)

    assert result.complete?, result.problems.inspect
    assert_equal ["Run.md", "fetch-mail/", "fetch-mail/SKILL.md", "normalize-mail/", "normalize-mail/SKILL.md"], files.keys.sort
    assert_equal ["normalize-mail/SKILL.md", "fetch-mail/SKILL.md"], declared(files["Run.md"]).skill_paths
    assert_equal [integration_reference], declared(files["fetch-mail/SKILL.md"], skill: true).integrations
    refute_match(/#{@library.id}|#{@library.slug}/, files.values.join)
  end

  test "a skill exports as itself" do
    skill = create_skill!(library: @library, name: "fetch-mail", integrations: [integration_reference])

    result = DependencyBundleExporter.call(root: skill, user: @user)

    assert result.complete?, result.problems.inspect
    assert_equal ["fetch-mail/", "fetch-mail/SKILL.md"], unzip(result.zip).keys.sort
  end

  test "a skill's support files and directories come with it" do
    skill = create_skill!(library: @library, name: "fetch-mail")
    SkillFileManager.add_file!(skill_id: skill.id, directory: "scripts/", filename: "fetch.py", body: "print('hi')\n", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "assets/", filename: "logo.png", body: sample_png, user: @user)

    files = unzip(DependencyBundleExporter.call(root: skill, user: @user).zip)

    assert_equal "print('hi')\n", files["fetch-mail/scripts/fetch.py"]
    assert_equal sample_png.b, files["fetch-mail/assets/logo.png"].b
  end

  test "a missing dependency leaves the bundle incomplete but still exports the file" do
    item = make_prompt("Run.md", skills: ["gone/SKILL.md"]).content_item

    result = DependencyBundleExporter.call(root: item, user: @user)

    assert_not result.complete?
    assert_match "gone/SKILL.md", result.problems.join
    assert_equal ["gone/SKILL.md"], declared(unzip(result.zip)["Run.md"]).skill_paths
  end

  # Collecting dependencies never goes around a person's access: a skill the
  # exporter's reader cannot read stays out, and the bundle says so.
  test "a skill its reader cannot read is left out and named" do
    create_skill!(library: @library, name: "normalize-mail")
    prompts = create_folder!(library: @library, name: "Prompts")
    item = make_prompt("Run.md", folder: prompts, skills: ["../normalize-mail/SKILL.md"]).content_item
    reader = create_user!("reader")
    grant!(reader, prompts, role: "viewer")

    result = DependencyBundleExporter.call(root: item, user: reader)

    assert_not result.complete?
    assert_match "which you cannot read", result.problems.join
    assert_equal ["Run.md"], unzip(result.zip).keys
  end

  test "an unsupported declaration travels byte for byte" do
    item = make_prompt("Run.md", declaration: "{\"version\": 2, \"anything\": true}").content_item

    files = unzip(DependencyBundleExporter.call(root: item, user: @user).zip)

    assert_includes files["Run.md"], "{\"version\": 2, \"anything\": true}"
  end

  test "an exported skill keeps a name equal to its directory" do
    create_skill!(library: @library, name: "helper")
    nested = create_folder!(library: @library, name: "Nested")
    create_skill!(library: @library, name: "helper", parent: nested)
    item = make_prompt("Run.md", skills: ["helper/SKILL.md", "Nested/helper/SKILL.md"]).content_item

    files = unzip(DependencyBundleExporter.call(root: item, user: @user).zip)

    assert_equal ["helper/SKILL.md", "helper-2/SKILL.md"], declared(files["Run.md"]).skill_paths
    assert_equal "helper-2", ContentItem::Frontmatter.parse(files["helper-2/SKILL.md"])[:user_frontmatter]["name"]
  end

  private

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration)
  end

  def declared(bytes, skill: false)
    RequirementsDeclaration.from_frontmatter(ContentItem::Frontmatter.parse(bytes)[:user_frontmatter], skill: skill)
  end

  def unzip(bytes)
    result = {}
    Zip::File.open_buffer(bytes) do |zip|
      zip.each { |entry| result[entry.name] = entry.directory? ? "" : entry.get_input_stream.read }
    end
    result
  end
end
