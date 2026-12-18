# frozen_string_literal: true

require "test_helper"

module Ui
  # The engine's badge: a word in one of five tones, named by tone and label
  # or by one of the library's own statuses.
  class StatusBadgeComponentTest < ViewComponent::TestCase
    # A badge is handed to an <h1> as a suffix, and h1-h3 are set in the
    # serif. The reset belongs on the badge, where it fixes every heading at
    # once, and KindBadgeComponent has it too.
    test "a badge sets its own family, so a heading cannot lend it the serif" do
      render_inline StatusBadgeComponent.new(tone: :info, label: "Syncing")

      assert_selector "span.font-sans.normal-case.tracking-normal", text: "Syncing"
    end

    test "a tone and a label draw any word in that tone" do
      render_inline StatusBadgeComponent.new(tone: :success, label: "Default", size: :xs)
      assert_selector "span.bg-success-container.text-success.border-success\\/20.text-label-sm", text: "Default"

      render_inline StatusBadgeComponent.new(tone: :warning, label: "Waiting")
      assert_selector "span.bg-warning-container", text: "Waiting"
    end

    test "the library's own statuses name their tone and their word" do
      render_inline StatusBadgeComponent.new(status: :read_only, size: :xs)
      assert_selector "span.bg-muted", text: "Read-only"

      render_inline StatusBadgeComponent.new(status: :editor, label: "Editor")
      assert_selector "span.bg-muted", text: "Editor"

      render_inline StatusBadgeComponent.new(status: "type_string", label: "string")
      assert_selector "span.bg-muted", text: "string"
    end

    # The table holds what the library itself has and nothing else: a host
    # that badges states of its own keeps their tones in a table of its own.
    test "the table holds only the library's statuses" do
      assert_equal %i[read_only custom viewer editor member admin
        type_string type_number type_boolean type_object type_array], StatusBadgeComponent::STATUSES.keys
    end

    test "a status the table does not know is neutral, in its own word" do
      render_inline StatusBadgeComponent.new(status: :elsewhere)

      assert_selector "span.bg-muted", text: "Elsewhere"
    end

    test "a count is said with the word" do
      render_inline StatusBadgeComponent.new(status: :editor, count: 2)

      assert_selector "span", text: "2 Editors"
    end

    test "an unknown tone falls to neutral" do
      render_inline StatusBadgeComponent.new(tone: :chartreuse, label: "Odd")

      assert_selector "span.bg-muted.text-muted-foreground", text: "Odd"
    end
  end
end
