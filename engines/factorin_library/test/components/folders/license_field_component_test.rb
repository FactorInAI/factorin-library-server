# frozen_string_literal: true

require "test_helper"

class Folders::LicenseFieldComponentTest < ViewComponent::TestCase
  FormObject = Struct.new(:license)

  def build_form
    ActionView::Helpers::FormBuilder.new(
      :note,
      FormObject.new,
      vc_test_controller.view_context,
      {}
    )
  end

  def render_component(**options)
    render_inline(Folders::LicenseFieldComponent.new(form: build_form, **options))
  end

  test "renders options in order with Proprietary last, directly before Custom" do
    render_component

    option_labels = page.all("li[role='option']", visible: :all).map { |li| li.text(:all).strip }
    assert_equal Folders::LicenseFieldComponent::LICENSES + ["Custom..."], option_labels
    assert_equal "Proprietary", Folders::LicenseFieldComponent::LICENSES.last
    assert_equal ["Proprietary", "Custom..."], option_labels.last(2)
  end

  test "defaults to None and selects a known license value" do
    render_component
    assert_selector "li[data-id='None'][aria-selected='true']", visible: :all

    render_component(value: "MIT")
    assert_selector "li[data-id='MIT'][aria-selected='true']", visible: :all
    assert_selector "div[data-license-selector-target='customContainer'].hidden"
  end

  test "custom value selects Custom and shows the populated text input" do
    render_component(value: "See LICENSE.txt")

    assert_selector "li[data-id='__custom__'][aria-selected='true']", visible: :all
    assert_selector "input[data-license-selector-target='customInput'][value='See LICENSE.txt']"
    assert_no_selector "div[data-license-selector-target='customContainer'].hidden"
    assert_selector "input[type='hidden'][name='note[license]'][value='See LICENSE.txt']", visible: :all
  end

  test "readonly renders the value as text without a select" do
    render_component(value: "CC-BY-4.0", readonly: true)

    assert_text "CC-BY-4.0"
    assert_no_selector "select"
    assert_no_selector "input", visible: :all
  end

  test "readonly shows an inherited license and names where it comes from" do
    source = Folder.new(name: "Handbook", license: "MIT")
    render_component(value: nil, readonly: true, inherited_from: source)

    assert_text "MIT"
    assert_text "Inherited from Handbook"
  end

  test "an inherited license is explained in edit mode but the row's own value is what is submitted" do
    source = Folder.new(name: "Handbook", license: "MIT")
    render_component(value: nil, inherited_from: source)

    assert_text "inherited from Handbook"
    assert_selector "li[data-id='None'][aria-selected='true']", visible: :all
    assert_selector "input[type='hidden'][name='note[license]'][value='None']", visible: :all
  end

  test "a row with its own license shows it and does not mention the ancestor" do
    source = Folder.new(name: "Handbook", license: "MIT")
    render_component(value: "Apache-2.0", readonly: true, inherited_from: source)

    assert_text "Apache-2.0"
    assert_no_text "Inherited from"
  end

  test "container classes default to the properties-pane styling and can be overridden" do
    render_component
    assert_selector "div.px-8.py-4.border-b"

    render_component(container_classes: "form-group")
    assert_selector "div.form-group"
    assert_no_selector "div.px-8"
  end
end
