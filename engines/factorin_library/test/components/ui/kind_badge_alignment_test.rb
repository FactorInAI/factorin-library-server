# frozen_string_literal: true

require "test_helper"

module Ui
  # A badge annotates the word beside it, so it must sit on that word's line.
  # `leading-tight` would give it a line box of its own — 15px against the
  # 14.4px `label-sm` sets on a tab — and land its glyphs 0.70px low, which a
  # filled background makes visible. Measured on a tab: changing the badge's
  # own BOX leaves the offset at 0.70, and inheriting the leading takes it to
  # 0.00.
  class KindBadgeAlignmentTest < ViewComponent::TestCase
    test "the badge sets no leading of its own" do
      render_inline Ui::KindBadgeComponent.new(label: "Skill", tone: :kind)

      classes = page.find("span")[:class].split
      leading = classes.grep(/\Aleading-/)

      assert_empty leading,
        "a badge that sets its own line-height stops sharing the line of the word it annotates"
    end

    test "it still carries its tone and stays inline" do
      render_inline Ui::KindBadgeComponent.new(label: "Skill", tone: :kind)

      assert_selector "span.inline-block.bg-info-container.text-info", text: "Skill"
    end
  end
end
