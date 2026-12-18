# frozen_string_literal: true

require "test_helper"

# One subhead over every section of a page.
class Ui::SubheadComponentTest < ViewComponent::TestCase
  test "a subhead label on a rule, at the level the page needs" do
    render_inline Ui::SubheadComponent.new(title: "Notes")
    assert_selector "div[class*='border-b'] > h2.subhead-label", text: "Notes"

    render_inline Ui::SubheadComponent.new(title: "Mirrors", level: 3, id: "mirrors")
    assert_selector "h3.subhead-label#mirrors", text: "Mirrors"
  end

  # The block rides inside the heading, after the title; the actions sit at the
  # far end of the same line.
  test "badges follow the title and actions take the far end" do
    render_inline Ui::SubheadComponent.new(title: "Notes") do |header|
      header.with_actions { "<a href='/new'>Add note</a>".html_safe }
      "<span class='badge'>12</span>".html_safe
    end

    assert_selector "h2.subhead-label span.badge", text: "12"
    assert_selector "h2.subhead-label", text: /\ANotes ?12\z/, normalize_ws: true
    assert_selector "div a[href='/new']", text: "Add note"
  end
end
