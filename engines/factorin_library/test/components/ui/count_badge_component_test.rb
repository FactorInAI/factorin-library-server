# frozen_string_literal: true

require "test_helper"

# The number beside a label. Its one decision is when to say nothing.
class Ui::CountBadgeComponentTest < ViewComponent::TestCase
  test "shows the count" do
    render_inline Ui::CountBadgeComponent.new(count: 12)

    assert_selector "span.rounded-full.bg-info-container.text-info", text: "12"
  end

  # Drawn from the one pill recipe, so a heading's casing cannot reach it.
  test "it wears the pill's type" do
    render_inline Ui::CountBadgeComponent.new(count: 3)

    assert_selector "span.font-medium.font-sans.normal-case.tracking-normal.tabular-nums", text: "3"
  end

  # Absent rather than "0": the label is quiet when there is nothing behind it.
  test "is absent when there is nothing to count" do
    render_inline Ui::CountBadgeComponent.new(count: 0)

    assert_no_selector "span"
  end
end
