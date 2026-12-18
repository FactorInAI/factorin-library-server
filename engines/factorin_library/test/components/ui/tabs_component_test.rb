# frozen_string_literal: true

require "test_helper"

class Ui::TabsComponentTest < ViewComponent::TestCase
  test "a link tab is current by data-active and aria-current, and carries its count" do
    render_inline(Ui::TabsComponent.new(label: "Library")) do |strip|
      strip.with_tab(label: "Notes", href: "/n", current: true, count: 3)
      strip.with_tab(label: "Prompts", href: "/p", count: 0)
    end

    assert_selector "nav[aria-label=Library] a[data-active=true][aria-current=page]", text: "Notes3"
    assert_selector "a[href='/p']:not([data-active])", text: "Prompts"
  end

  test "a tab without an href is a button its controller marks" do
    render_inline(Ui::TabsComponent.new) do |strip|
      strip.with_tab(label: "Files", data: {tabs_target: "tab"})
    end

    assert_selector "button[type=button][data-tabs-target=tab]", text: "Files"
  end

  # A negative margin inside overflow-x-auto draws a vertical scrollbar.
  test "the strip never scrolls vertically" do
    render_inline(Ui::TabsComponent.new) { it.with_tab(label: "A", href: "/a") }

    assert_selector "nav.overflow-y-hidden"
    assert_no_selector "nav .-mb-px"
  end

  # A kind badge beside the label wears the kind's blue unless the tab asks
  # for another tone.
  test "a badge defaults to the kind tone" do
    render_inline(Ui::TabsComponent.new) { it.with_tab(label: "Files", href: "/f", badge: "New") }

    assert_selector "a span.bg-info-container.text-info", text: "New"
  end
end
