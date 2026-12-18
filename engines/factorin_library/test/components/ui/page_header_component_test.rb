# frozen_string_literal: true

require "test_helper"

# The page title, and the one-segment breadcrumb it can carry.
class Ui::PageHeaderComponentTest < ViewComponent::TestCase
  test "a title stands alone" do
    render_inline Ui::PageHeaderComponent.new(title: "Notes")

    assert_selector "h1", text: "Notes"
    assert_no_selector "h1 a"
  end

  # The parent is the link and the title is not: you are already here.
  test "a parent is drawn before the title, linked, with a separator between" do
    render_inline Ui::PageHeaderComponent.new(title: "Notes", parent: {label: "Library", path: "/acme"})

    assert_selector "h1", text: %r{\ALibrary / Notes\z}, normalize_ws: true
    assert_selector "h1 a[href='/acme']", text: "Library"
    assert_no_selector "h1 a", text: "Notes"
  end
end
