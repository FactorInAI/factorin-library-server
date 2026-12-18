# frozen_string_literal: true

require "test_helper"

class Ui::EmptyStateComponentTest < ViewComponent::TestCase
  test "the line variant is one sentence" do
    render_inline(Ui::EmptyStateComponent.new(message: "No notes yet."))

    assert_selector "p", text: "No notes yet."
    assert_no_selector "svg"
  end

  # The icon is a glyph by name, drawn inline, so it shows on a host that
  # loads no icon font.
  test "the panel variant draws its icon as a glyph" do
    render_inline(Ui::EmptyStateComponent.new(variant: :panel, message: "No tags yet",
      description: "Tags appear here once they're applied.", icon: :tag))

    assert_selector "svg[data-icon='tag']"
    assert_no_selector "i"
    assert_selector "p", text: "No tags yet"
    assert_selector "p", text: "Tags appear here once they're applied."
  end

  test "the panel variant draws no icon unless given one" do
    render_inline(Ui::EmptyStateComponent.new(variant: :panel, message: "Nothing here"))

    assert_no_selector "svg"
  end
end
