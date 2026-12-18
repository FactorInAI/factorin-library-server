# frozen_string_literal: true

require "test_helper"

module Versions
  # A history is drawn a page at a time, newest first, each page leaving a
  # frame that loads the next; a run of versions that fold together is never
  # split between two pages.
  class PagingTest < ViewComponent::TestCase
    setup do
      @user = create_user!("author")
      @library = create_library!(name: "Long History", owner: @user)
      @item = create_note!(library: @library, name: "Plan.md", body: "a", user: @user, source: "editor").item
      first = @item.versions.sole
      2.upto(120) { |number| first.dup.tap { it.version_number = number }.save! }
    end

    def history_page(before = nil, component: Versions::ContentHistoryComponent)
      component.new(content_item: @item, before: before)
    end

    test "120 versions are three pages, and each leaves the cursor for the next" do
      first = history_page
      assert_equal (71..120).to_a.reverse, first.versions.map(&:version_number)
      assert first.older?
      assert_equal 71, first.older_before

      second = history_page(first.older_before)
      assert_equal (21..70).to_a.reverse, second.versions.map(&:version_number)

      third = history_page(second.older_before)
      assert_equal (1..20).to_a.reverse, third.versions.map(&:version_number)
      assert_not third.older?
    end

    # A host folds a burst together (#folded_with?): here versions 60 to 80,
    # across the first page's boundary at 71.
    class Folding < Versions::ContentHistoryComponent
      def folded_with?(newer, older) = newer.version_number.between?(61, 80) && older.version_number.between?(60, 79)
    end

    test "a page never ends inside a fold: the first takes the rest of it" do
      first = history_page(component: Folding)
      assert_equal 60, first.versions.last.version_number
      assert_equal (60..80).to_a.reverse, first.groups.find { it.size > 1 }.map(&:version_number)

      second = history_page(first.older_before, component: Folding)
      assert_equal 59, second.versions.first.version_number
      assert(second.groups.all? { it.size == 1 })
    end

    test "the newest page leaves a lazy frame for the next, and a later page is rows alone in its own frame" do
      with_controller_class(ContentItemVersionsController) do
        render_inline(history_page)
        frame_id = "#{dom_id(@item, :versions)}_before_71"
        assert_selector "turbo-frame##{dom_id(@item, :versions)}"
        assert_selector "turbo-frame##{frame_id}[loading=lazy][src*='before=71']"
        assert_selector "li article", count: 50

        render_inline(history_page(71))
        assert_selector "turbo-frame##{frame_id} > ul li article", count: 50
        assert_no_selector "turbo-frame##{frame_id} > div.h-4"
      end
    end

    test "lazily, the tab draws only the frame its first page loads into" do
      with_controller_class(ContentItemVersionsController) do
        render_inline(Versions::ContentHistoryComponent.new(content_item: @item, lazy: true))
      end

      assert_selector "turbo-frame##{dom_id(@item, :versions)}[loading=lazy][src$='?mode=history']"
      assert_no_selector "li article"
    end

    private

    def dom_id(...) = ActionView::RecordIdentifier.dom_id(...)
  end
end
