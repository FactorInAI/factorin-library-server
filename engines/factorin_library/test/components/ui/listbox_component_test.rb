# frozen_string_literal: true

require "test_helper"

class Ui::ListboxComponentTest < ViewComponent::TestCase
  def options
    [
      {id: "1", label: "Airtable", sublabel: "Data service"},
      {id: "2", label: "Notion", sublabel: "Data service"},
      {id: "3", label: "Slack", sublabel: "Account service"}
    ]
  end

  test "renders each option with a lowercased search haystack" do
    render_inline(Ui::ListboxComponent.new(name: "svc", options: options))

    assert_selector "li[role='option']", count: 3
    assert_selector "li[data-id='1'][data-search='airtable data service']"
    assert_selector "li[data-id='3'][data-search='slack account service']"
  end

  test "a muted option renders its label gray and italic in the list and, when selected, in the trigger" do
    muted_options = [{id: "", label: "No credential selected", muted: true}] + options
    render_inline(Ui::ListboxComponent.new(name: "svc", selected_id: "", options: muted_options))

    # The dropdown option reads as absence…
    assert_selector "li[data-id=''] span.italic.text-muted-foreground", text: "No credential selected"
    # …and so does the trigger display when it is the current selection.
    assert_selector "[data-listbox-target='display'] span.italic.text-muted-foreground", text: "No credential selected"
    # A real option keeps normal styling.
    assert_no_selector "li[data-id='1'] span.italic"
  end

  test "non-searchable listbox has no search box and is not flagged searchable" do
    render_inline(Ui::ListboxComponent.new(name: "svc", options: options))

    assert_selector "[data-controller='listbox'][data-listbox-searchable-value='false']"
    assert_no_selector "[data-listbox-target='search']"
    assert_no_selector "[data-listbox-target='empty']"
  end

  test "searchable listbox renders a filter box and empty-state row" do
    render_inline(Ui::ListboxComponent.new(
      name: "svc", options: options, searchable: true, search_placeholder: "Search integrations…"
    ))

    assert_selector "[data-controller='listbox'][data-listbox-searchable-value='true']"
    assert_selector "input[data-listbox-target='search'][placeholder='Search integrations…']"
    assert_selector "input[data-listbox-target='search'][data-action*='input->listbox#filter']"
    assert_selector "[data-listbox-target='empty']", text: "No matches"
  end

  test "visible_limit is exposed to the controller" do
    render_inline(Ui::ListboxComponent.new(
      name: "svc", options: options, searchable: true, visible_limit: 8
    ))

    assert_selector "[data-controller='listbox'][data-listbox-visible-limit-value='8']"
  end

  test "option_search_text handles a missing sublabel" do
    component = Ui::ListboxComponent.new(name: "svc", options: [{id: "1", label: "Airtable"}])
    option = component.options.first

    assert_equal "airtable", component.option_search_text(option)
  end

  test "input_data lands on the hidden input as data attributes" do
    render_inline Ui::ListboxComponent.new(
      name: "run_step[source]", selected_id: "github",
      options: [{id: "github", label: "GitHub"}],
      input_data: {github_fields_target: "source", input_key: "source"}
    )

    assert_selector "input[type='hidden'][name='run_step[source]'][value='github']" \
      "[data-listbox-target='input'][data-github-fields-target='source'][data-input-key='source']", visible: :all
  end

  test "the placeholder is exposed to the controller so a parent can clear the pick" do
    render_inline Ui::ListboxComponent.new(
      name: "run_step[ai_model_id]", placeholder: "Select model...", options: [{id: "m", label: "M"}]
    )

    assert_selector "[data-controller='listbox'][data-listbox-placeholder-value='Select model...']"
    assert_selector "button[aria-haspopup='listbox']", text: "Select model..."
  end

  test "a nil name renders a hidden input that nothing submits" do
    render_inline Ui::ListboxComponent.new(
      name: nil, selected_id: "MIT", options: [{id: "MIT", label: "MIT"}]
    )

    assert_selector "input[type='hidden'][data-listbox-target='input']", visible: :all
    assert_no_selector "input[type='hidden'][name]", visible: :all
  end
  # `required:` cannot ride on the hidden input as an attribute — browsers
  # exempt hidden inputs from constraint validation, as they do the
  # type="button" trigger — so the flag reaches the controller, which enforces
  # it on submit.
  test "required reaches the controller, and is absent when it is not asked for" do
    render_inline Ui::ListboxComponent.new(
      name: "input_topic", required: true, options: [{id: "a", label: "A"}]
    )

    assert_selector "[data-controller='listbox'][data-listbox-required-value='true']"
    assert_no_selector "input[type='hidden'][required]", visible: :all

    render_inline Ui::ListboxComponent.new(
      name: "input_topic", options: [{id: "a", label: "A"}]
    )

    assert_no_selector "[data-listbox-required-value]"
  end

  test "a badge is drawn after the label, on the row and on the trigger when picked" do
    badged = [{id: "1", label: "Work key", badge: "Default"}, {id: "2", label: "Personal key"}]
    render_inline(Ui::ListboxComponent.new(name: "credential", selected_id: "1", options: badged))

    assert_selector "li[data-id='1'] span.bg-success-container", text: "Default"
    assert_no_selector "li[data-id='2']", text: "Default"
    assert_selector "[data-listbox-target='display']", text: "Default"
  end

  # An option's mark is whatever its emblem callable answers, called once for
  # the row and once more for the trigger when it is picked, since a component
  # renders once.
  test "an emblem is drawn on the row and, when picked, on the trigger" do
    calls = 0
    emblem = lambda do
      calls += 1
      Ui::KindBadgeComponent.new(label: "Mark")
    end
    render_inline(Ui::ListboxComponent.new(name: "svc", selected_id: "1",
      options: [{id: "1", label: "Airtable", emblem: emblem}, {id: "2", label: "Notion"}]))

    assert_selector "li[data-id='1'] span.bg-info-container", text: "Mark"
    assert_selector "[data-listbox-target='display'] span.bg-info-container", text: "Mark"
    assert_no_selector "li[data-id='2'] span.bg-info-container"
    assert_equal 2, calls
  end

  # An option is data: a key the listbox does not draw is not taken.
  test "an option has no icon of its own" do
    refute_includes Ui::ListboxComponent::Option.members, :icon
  end
end
