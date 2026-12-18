# frozen_string_literal: true

require "test_helper"

module Ui
  # The small word beside a thing that says what it is. It sits next to
  # headings and subhead labels that uppercase their own contents, so what it
  # refuses to inherit matters as much as what it draws.
  class KindBadgeComponentTest < ViewComponent::TestCase
    test "it draws the word it was given" do
      render_inline Ui::KindBadgeComponent.new(label: "Prompt")
      assert_selector "span", text: "Prompt"
    end

    test "nothing to say, nothing drawn" do
      render_inline Ui::KindBadgeComponent.new(label: nil)
      assert_no_selector "span"

      render_inline Ui::KindBadgeComponent.new(label: "")
      assert_no_selector "span"
    end

    # A .subhead-label uppercases and letter-spaces everything inside it. A
    # badge that went along with that would read as a word being shouted.
    test "it refuses the casing and tracking of the heading it sits in" do
      render_inline Ui::KindBadgeComponent.new(label: "Skill")

      assert_selector "span.normal-case"
      assert_selector "span.tracking-normal"
      assert_selector "span.font-sans"
    end

    # `info` is the app's blue and says what a thing IS.
    test "a kind wears the info blue" do
      render_inline Ui::KindBadgeComponent.new(label: "Skill")
      assert_selector "span.bg-info-container.text-info", text: "Skill"

      render_inline Ui::KindBadgeComponent.new(label: "Prompt", tone: :kind)
      assert_selector "span.bg-info-container.text-info", text: "Prompt"
    end

    # One tone for what a thing is. A second key with the same blue would name
    # a question the badge does not answer, so there is none: an unknown tone
    # falls to the kind's, as below.
    test "the kind tones are kind, neutral and success" do
      assert_equal %i[kind neutral success], Ui::KindBadgeComponent::TONES.keys
    end

    # Provenance is not a kind, and it steps back from the word it sits beside.
    test "provenance stays quieter than a kind" do
      render_inline Ui::KindBadgeComponent.new(label: "Obsidian", tone: :neutral)

      assert_selector "span.bg-muted.text-muted-foreground", text: "Obsidian"
      assert_no_selector "span.bg-info-container"
    end

    test "an unknown tone falls back to the kind's rather than to nothing" do
      render_inline Ui::KindBadgeComponent.new(label: "Skill", tone: :chartreuse)
      assert_selector "span.bg-info-container"
    end
  end
end
