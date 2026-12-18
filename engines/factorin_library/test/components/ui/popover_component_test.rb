# frozen_string_literal: true

require "test_helper"

class Ui::PopoverComponentTest < ViewComponent::TestCase
  test "it opens on hover and holds its content in a hidden panel" do
    render_inline(Ui::PopoverComponent.new) do |popover|
      popover.with_popover_trigger { "v3" }
      popover.with_popover_content { "Roll back to here" }
    end

    assert_selector "[data-controller='popover'][data-action='mouseenter->popover#show mouseleave->popover#hide']"
    assert_selector "span", text: "v3"
    assert_selector "[data-popover-target='content'].hidden", text: "Roll back to here", visible: :all
  end

  # The panel sits above the trigger with a gap; the controller hides it on
  # mouseleave, so the strip under the panel keeps the pointer inside while it
  # crosses that gap.
  test "the panel bridges the gap to its trigger" do
    render_inline(Ui::PopoverComponent.new) do |popover|
      popover.with_popover_content { "Details" }
    end

    panel = page.find("[data-popover-target='content']", visible: :all)
    assert_includes panel[:class].split, "mb-2"
    assert_includes panel[:class].split, "after:top-full"
    assert_includes panel[:class].split, "after:h-3"
  end
end
