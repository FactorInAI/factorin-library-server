# frozen_string_literal: true

require "test_helper"

class Ui::AlertComponentTest < ViewComponent::TestCase
  test "renders a single message" do
    render_inline(Ui::AlertComponent.new(message: "Something went wrong"))

    assert_selector "p", text: "Something went wrong"
    assert_selector "svg[data-icon='warning-circle']"
  end

  test "renders model errors as a list" do
    errors = ActiveModel::Errors.new(Object.new)
    errors.add(:base, "First problem")
    errors.add(:base, "Second problem")

    render_inline(Ui::AlertComponent.new(errors: errors))

    assert_selector "li", text: "First problem"
    assert_selector "li", text: "Second problem"
  end

  # Messages carry user text — an error from elsewhere, a record's name in a validation
  # message — so they are escaped. A caller that wants markup builds it with
  # safe_join and tag, which escape the user's part.
  test "escapes a message and keeps a caller's safe markup" do
    render_inline(Ui::AlertComponent.new(message: "<img src=x onerror=alert(1)>"))
    assert_no_selector "img"
    assert_text "<img src=x onerror=alert(1)>"

    errors = ActiveModel::Errors.new(Object.new)
    errors.add(:base, "<b>one</b>")
    errors.add(:base, "two")
    render_inline(Ui::AlertComponent.new(errors: errors))
    assert_no_selector "li b"

    render_inline(Ui::AlertComponent.new(message: ActionController::Base.helpers.safe_join(["in ", ActionController::Base.helpers.tag.span("<script>x</script>", class: "name")])))
    assert_selector "span.name", text: "<script>x</script>"
    assert_no_selector "script"
  end

  test "does not render when there is nothing to show" do
    render_inline(Ui::AlertComponent.new(message: nil))

    assert_no_selector "div"
  end

  # One warning color, named for the job rather than the hue: amber and yellow
  # would be two spellings of the same signal.
  test "warning variant wears the warning tone" do
    render_inline(Ui::AlertComponent.new(variant: :warning, message: "Heads up"))

    assert_selector "div.bg-warning-container.text-warning", text: "Heads up"
    assert_no_selector "div[class*='amber']"
  end
end
