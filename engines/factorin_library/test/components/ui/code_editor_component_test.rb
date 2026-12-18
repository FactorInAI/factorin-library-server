# frozen_string_literal: true

require "test_helper"

class Ui::CodeEditorComponentTest < ViewComponent::TestCase
  FormObject = Struct.new(:body)

  def render_component(**options)
    form = ActionView::Helpers::FormBuilder.new(:note, FormObject.new("Hello"), vc_test_controller.view_context, {})
    render_inline(Ui::CodeEditorComponent.new(form: form, field_name: :body, **options))
  end

  test "a markdown body being written offers dictation, hidden until the browser can" do
    render_component(language: "markdown")

    assert_selector "[data-controller='codemirror-editor dictation']"
    assert_selector "button[hidden][data-dictation-target='button'][aria-label='Dictate']", visible: :all
  end

  test "a read-only body and a code file offer none" do
    render_component(language: "markdown", readonly: true)
    assert_no_selector "[data-dictation-target]", visible: :all

    render_component(language: "ruby")
    assert_no_selector "[data-dictation-target]", visible: :all
    assert_selector "[data-controller='codemirror-editor']"
  end
end
