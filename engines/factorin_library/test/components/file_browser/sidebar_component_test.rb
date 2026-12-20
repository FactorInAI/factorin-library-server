# frozen_string_literal: true

require "test_helper"

# One column, on either side of a page: the start one holds the tree, the end
# one the library's activity, and each is a drawer on a phone.
class FileBrowser::SidebarComponentTest < ViewComponent::TestCase
  test "the start column borders the page on its right and opens from the left" do
    render_inline(FileBrowser::SidebarComponent.new) { |sidebar| sidebar.with_body { "tree" } }

    assert_selector "aside.border-e.expanded", text: "tree"
    assert_selector "dialog.slideover.drawer-start", visible: :all
    assert_selector "dialog span.subhead-label + button", text: "Close", visible: :all
    assert_selector "dialog span", text: "Library", visible: :all
    assert_selector "button[aria-label='#{I18n.t("factorin_library.file_browser.sidebar.toggle")}']"
  end

  test "the end column borders the page on its left, names what it holds and opens from the right" do
    render_inline(FileBrowser::SidebarComponent.new(side: :end, icon: :list_bullets, label: "Activity")) do |panel|
      panel.with_body { "feed" }
    end

    assert_selector "aside.border-s.expanded h2", text: "Activity"
    assert_selector "aside", text: "feed"
    assert_selector "dialog.slideover.ms-auto:not(.drawer-start)", visible: :all
    assert_selector "dialog span.subhead-label", text: "Activity", visible: :all
    assert_selector "button[aria-label='Show or hide Activity']"
    assert_selector "button[aria-label='Open Activity']"
  end

  test "the body is drawn once, for the drawer to borrow" do
    render_inline(FileBrowser::SidebarComponent.new(side: :end, label: "Activity")) { |panel| panel.with_body { "feed" } }

    assert_selector "[data-sidebar-toggle-target='body']", count: 1
  end
end
