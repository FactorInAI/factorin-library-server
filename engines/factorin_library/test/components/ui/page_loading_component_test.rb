# frozen_string_literal: true

require "test_helper"

class Ui::PageLoadingComponentTest < ViewComponent::TestCase
  test "renders spinner icon" do
    render_inline(Ui::PageLoadingComponent.new)

    assert_selector "svg.animate-spin[data-icon*='spinner']"
  end

  test "renders label when provided" do
    render_inline(Ui::PageLoadingComponent.new(label: "Syncing…"))

    assert_selector "span", text: "Syncing…"
  end

  test "does not render label span when label is nil" do
    render_inline(Ui::PageLoadingComponent.new)

    assert_no_selector "span"
  end

  test "does not render label span when label is blank" do
    render_inline(Ui::PageLoadingComponent.new(label: ""))

    assert_no_selector "span"
  end

  test "renders full-pane centering container" do
    render_inline(Ui::PageLoadingComponent.new)

    assert_selector "div.flex.flex-1.items-center.justify-center.h-full.w-full"
  end
end
