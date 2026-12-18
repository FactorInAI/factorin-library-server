# frozen_string_literal: true

require "test_helper"
require "zip"

# The portable-content check: a prompt's dependency bundle leaves one library
# and arrives in another with nothing but its files. The bundle holds a
# prompt that requires a skill and an integration, and a skill that requires
# the same integration. Where it lands, nothing knows the integration: the
# skill resolves, because a skill path names a folder that came along, and
# the integration reference stays in each file exactly as it was written, for
# a host that does know it.
#
# Three forms. Within one host, the first test exports and imports. Across
# hosts, one host's run writes its bundle to the file
# FACTORIN_PORTABLE_BUNDLE_OUT names, and another's reads the file
# FACTORIN_PORTABLE_BUNDLE_IN names, with the reference the exporter wrote
# beside it; each of those two cases skips without its variable.
class PortableContentTest < ActiveSupport::TestCase
  PROMPT = "Triage mail.md"
  SKILL = "normalize-mail"

  setup do
    @user = create_user!("owner")
  end

  test "a bundle exported from one library imports into another that knows no integration" do
    bundle = export_bundle(integration_reference)

    assert_imports bundle, integration_reference
  end

  test "writes its bundle for another host to import" do
    path = ENV["FACTORIN_PORTABLE_BUNDLE_OUT"].presence || skip("no FACTORIN_PORTABLE_BUNDLE_OUT to write a bundle to")

    File.binwrite(path, export_bundle(integration_reference))
    File.write("#{path}.reference.json", JSON.generate(integration_reference))

    assert_operator File.size(path), :>, 0
  end

  test "imports the bundle another host exported" do
    path = ENV["FACTORIN_PORTABLE_BUNDLE_IN"].presence || skip("no FACTORIN_PORTABLE_BUNDLE_IN to read a bundle from")

    assert_imports File.binread(path), JSON.parse(File.read("#{path}.reference.json"))
  end

  private

  # A library holding a prompt beside the skill it requires, both requiring
  # `reference`, and the prompt's dependency bundle from it.
  def export_bundle(reference)
    origin = create_library!(name: "Portable origin", owner: @user)
    tools = create_folder!(library: origin, name: "Tools")
    create_skill!(library: origin, name: SKILL, parent: tools, user: @user, integrations: [reference])
    prompts = create_folder!(library: origin, name: "Prompts")
    prompt = create_requiring_prompt!(library: origin, name: PROMPT, folder: prompts, user: @user,
      integrations: [reference], skills: ["../Tools/#{SKILL}/SKILL.md"])

    result = DependencyBundleExporter.call(root: prompt.content_item, user: @user)
    assert result.complete?, result.problems.inspect
    result.zip
  end

  # Uploads `bundle` as the ZIP it is into a folder of a second library whose
  # host resolves no integration, makes the prompt a prompt again (an
  # uploaded markdown file is a note), and checks what arrived.
  def assert_imports(bundle, reference)
    destination = create_library!(name: "Portable destination", owner: @user)
    inbox = create_folder!(library: destination, name: "inbox")

    prompt = resolving_no_integration do
      uploaded = FolderUploader.call(library: destination, folder: inbox, user: @user,
        files: [{path: "bundle.zip", file: StringIO.new(bundle)}])
      assert_empty uploaded.errors
      assert_equal [PROMPT, "#{SKILL}/SKILL.md"], uploaded.created.sort

      note = inbox.content_items.find_by!(name: PROMPT)
      ContentItemConverter.convert!(item_id: note.id, to_kind: "prompt", user: @user).content_item
    end

    skill = inbox.children.find_by!(name: SKILL)
    assert skill.skill?, "the skill's directory arrived as a skill"
    assert_equal [skill.id], prompt.required_skills.pluck(:id), "the skill resolved where it landed"
    assert_equal [skill], RequirementsProjector.read(prompt).skills
    assert_empty prompt.content_requirements.skills.unresolved

    # Nothing here knows the integration, so no row names one...
    assert_empty prompt.content_requirements.where.not(requirement_type: ContentRequirement::SKILL_TYPE).resolved
    assert_empty skill.content_requirements.resolved

    # ...and both files still say what they need, as they were written.
    assert_equal [reference], declaration_of(prompt).integrations
    assert_equal ["#{SKILL}/SKILL.md"], declaration_of(prompt).skill_paths
    assert_equal [reference], declaration_of(skill, skill: true).integrations
  end

  def declaration_of(owner, skill: false)
    RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(owner), skill: skill)
  end

  # The host resolving no integration reference for the length of the block:
  # its resolver, where it has one, answers nil for every reference. A host
  # with none already resolves nothing.
  def resolving_no_integration
    original = FactorinLibrary.config.resolve_integration
    FactorinLibrary.config.resolve_integration = original && ->(_reference) {}
    yield
  ensure
    FactorinLibrary.config.resolve_integration = original
  end
end
