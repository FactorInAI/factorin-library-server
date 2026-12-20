# frozen_string_literal: true

require "test_helper"

class Ui::FeedComponentTest < ViewComponent::TestCase
  test "a feed with nothing in it says so" do
    render_inline(Ui::FeedComponent.new(empty_message: "Nothing yet."))

    assert_text "Nothing yet."
  end

  # Every row of a page can be left out after it was read (LibraryActivity).
  test "a first page with no rows and older ones behind it draws the way to them" do
    render_inline(Ui::FeedComponent.new(empty_message: "Nothing yet.")) do |feed|
      feed.with_continuation { "Older activity" }
    end

    assert_text "Older activity"
    assert_no_text "Nothing yet."
  end
end
