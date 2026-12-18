# frozen_string_literal: true

require "test_helper"

class Requirements::PromptSkillsComponentTest < ViewComponent::TestCase
  FormObject = Struct.new(:skill_requirement_ids)

  def setup
    @admin = create_user!("prompter")
    @library = create_library!(name: "Prompt skills", owner: @admin)
    @skill_folder = create_skill!(library: @library, name: "data-analysis")
    @skill_folder_b = create_skill!(library: @library, name: "github-search")
    @prompt = create_requiring_prompt!(library: @library, name: "Analyze.md",
      skills: ["data-analysis/SKILL.md", "github-search/SKILL.md"])
    @plain_item = create_prompt!(library: @library, name: "Plain.md").item
  end

  def build_form
    ActionView::Helpers::FormBuilder.new(
      :prompt,
      FormObject.new,
      vc_test_controller.view_context,
      {}
    )
  end

  def render_component(prompt: @prompt, readonly: false)
    component = Requirements::PromptSkillsComponent.new(
      form: build_form, prompt: prompt, readonly: readonly
    )
    component.stub(:search_skills_url, "/test/skills/search") do
      render_inline(component)
    end
  end

  test "renders skill chips for existing requirements in edit mode" do
    render_component

    assert_selector "[data-controller='content-item-search']"
    assert_selector "[data-item-id='#{@skill_folder.id}']"
    assert_selector "[data-item-id='#{@skill_folder_b.id}']"
    # A skill has one name and it is the folder's, kebab-cased as the agent
    # spec requires — which is what the chip shows.
    assert_selector ".item-title", text: "data-analysis"
    assert_selector ".item-title", text: "github-search"
  end

  def render_posted(selected, user:)
    component = Requirements::PromptSkillsComponent.new(
      form: build_form, prompt: @prompt, selected: selected, user: user
    )
    component.stub(:search_skills_url, "/test/skills/search") { render_inline(component) }
  end

  test "a posted choice is drawn in the order it was posted" do
    render_posted([@skill_folder_b.id, @skill_folder.id].to_json, user: @admin)

    assert_equal %w[github-search data-analysis], page.all(".item-title").map(&:text).map(&:strip)
  end

  # A member with folders of their own posts the id of a skill in somebody
  # else's: the page a refused save comes back to does not name it.
  test "a posted skill outside the person's folders is not drawn" do
    theirs = create_folder!(library: @library, name: "Theirs")
    reachable = create_skill!(library: @library, parent: theirs, name: "in-reach")
    elsewhere = create_skill!(library: @library, parent: create_folder!(library: @library, name: "Elsewhere"), name: "out-of-reach")
    member = create_user!("custom-prompter")
    grant!(member, theirs, role: "editor")

    render_posted([@skill_folder.id, reachable.id, elsewhere.id].to_json, user: member)

    # What the prompt requires already is on the page either way.
    assert_selector "[data-item-id='#{@skill_folder.id}']"
    assert_selector "[data-item-id='#{reachable.id}']"
    assert_no_selector "[data-item-id='#{elsewhere.id}']"
    assert_no_text "out-of-reach"
  end

  test "renders readonly mode with skill badges" do
    render_component(readonly: true)

    assert_no_selector "[data-controller='content-item-search']"
    assert_selector "span", text: "data-analysis"
    assert_selector "span", text: "github-search"
  end

  test "renders nothing in readonly mode when no requirements" do
    render_component(prompt: Prompt.new(@plain_item), readonly: true)

    assert_no_selector "div"
  end

  test "a read-only prompt whose skills do not resolve still says so" do
    item = @plain_item
    PromptManager.update!(item_id: item.id, user: @admin,
      user_frontmatter: {"metadata" => {RequirementsDeclaration::KEY => RequirementsDeclaration.build(skills: ["gone/SKILL.md"])}})

    render_component(prompt: Prompt.new(item.reload), readonly: true)

    assert_selector "li", text: /Missing\s+gone\/SKILL\.md\s+Not found, no such skill in this library/
    assert_no_selector "button[data-action='requirement-issue#remove']"
  end

  test "an issue in the editor can be removed, naming it for the save" do
    item = @plain_item
    PromptManager.update!(item_id: item.id, user: @admin,
      user_frontmatter: {"metadata" => {RequirementsDeclaration::KEY => RequirementsDeclaration.build(skills: ["../../x/SKILL.md"])}})

    render_component(prompt: Prompt.new(item.reload))

    assert_selector "li", text: /Ignored\s+\.\.\/\.\.\/x\/SKILL\.md\s+Not allowed, reference to a file outside this library/
    assert_selector "input[type=hidden][name='prompt[remove_requirements][]'][value='skills:{\"path\":\"../../x/SKILL.md\"}'][disabled]", visible: false
    assert_selector "button[data-action='requirement-issue#remove']"
  end

  test "renders search input in edit mode" do
    render_component

    assert_selector "input[placeholder='Type to search skills...']"
  end

  test "renders hidden field with selected skill IDs" do
    render_component

    assert_selector "input[type='hidden'][name='prompt[skill_requirement_ids]']", visible: false
  end

  test "configures stimulus controller for multi-select skill mode" do
    render_component

    assert_selector "[data-content-item-search-multiple-value='true']"
    assert_selector "[data-content-item-search-content-type-value='skill']"
  end

  test "renders remove buttons on chips in edit mode" do
    render_component

    assert_selector "button[data-action='click->content-item-search#removeChip']"
  end

  test "handles nil prompt gracefully" do
    render_component(prompt: nil)

    assert_selector "[data-controller='content-item-search']"
    assert_no_selector "[data-item-id]"
  end
end
