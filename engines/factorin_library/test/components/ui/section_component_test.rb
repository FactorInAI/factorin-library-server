# frozen_string_literal: true

require "test_helper"

module Ui
  # One section of a page that holds several: subhead, count, links, rows.
  class SectionComponentTest < ViewComponent::TestCase
    test "a section with rows draws its title, its count and its rows" do
      render_inline(SectionComponent.new(title: "Notes", count: 2, empty: "No notes yet.")) { "the rows" }

      assert_selector "h2", text: "Notes"
      assert_text "2"
      assert_text "the rows"
      assert_no_text "No notes yet."
    end

    test "an empty section says so instead of drawing its rows" do
      render_inline(SectionComponent.new(title: "Notes", count: 0, empty: "No notes yet.")) { "the rows" }

      assert_text "No notes yet."
      assert_no_text "the rows"
    end

    test "its links stand at the far end with a bar between them, and a nil is left out" do
      add = '<a href="/add">Add note</a>'.html_safe
      view_all = '<a href="/all">View all</a>'.html_safe

      render_inline(SectionComponent.new(title: "Notes", count: 1, empty: "None.", actions: [add, view_all]))
      assert_selector "a", text: "Add note"
      assert_selector "a", text: "View all"
      assert_selector "span", text: "|", count: 1

      render_inline(SectionComponent.new(title: "Notes", count: 1, empty: "None.", actions: [nil, view_all]))
      assert_no_selector "span", text: "|"
    end

    test "a note shows whether or not there are rows" do
      render_inline(SectionComponent.new(title: "Calls", count: 0, empty: "None.")) do |section|
        section.with_note { "Narrowed to this week." }
      end

      assert_text "Narrowed to this week."
      assert_text "None."
    end

    test "it takes the element and id it is given" do
      render_inline(SectionComponent.new(title: "Notes", count: 0, empty: "None.", tag: :section, id: "notes"))

      assert_selector "section#notes"
    end
  end
end
