require "test_helper"

module Versions
  # A content item's history, newest first, one row per version. Which
  # versions fold together is a host's to say; the library folds none.
  class ContentHistoryComponentTest < ViewComponent::TestCase
    setup do
      @user = create_user!("author")
      @library = create_library!(name: "History Orchard", owner: @user)
      @note = create_note!(library: @library, name: "Plan.md", body: "a", user: @user, source: "editor")
      @item = @note.item
    end

    def write(body, source: "mcp", message: nil)
      NoteManager.update!(item_id: @item.id, body: body, user: @user, source: source, message: message)
    end

    def component = Versions::ContentHistoryComponent.new(content_item: @item)

    test "versions are listed newest first" do
      write("b", source: "editor")
      write("c", source: "editor")

      assert_equal [3, 2, 1], component.versions.map(&:version_number)
    end

    # Each write from an AI app is a version of its own, and with no host to
    # say which belong together each stands alone.
    test "consecutive writes through one surface are not folded by default" do
      write("b")
      write("c")
      write("d")

      assert_equal [1, 1, 1, 1], component.groups.map(&:size)
    end

    test "every version is a row of its own, and nothing is folded" do
      write("b", message: "Outlined it")
      write("c", message: "Filled in the steps")

      render_inline(component)

      assert_selector "li article", count: 3
      assert_no_selector "details", visible: :all
      assert_text "Outlined it"
      assert_text "Filled in the steps"
    end

    test "a version with no source is not history" do
      @item.versions.first.update_columns(source: nil)
      write("b", source: "editor")

      assert_equal [2], component.versions.map(&:version_number)
    end

    test "the rows load each version's author with it" do
      assert_includes component.preloads, :user
      assert_predicate component.versions.first.association(:user), :loaded?
    end

    test "the fold label counts the versions behind the first" do
      write("b")
      write("c")

      history = component
      render_inline(history)
      assert_equal "2 earlier versions", history.fold_label(history.versions.to_a)
    end

    test "rollback is offered to a viewer who may write" do
      write("b", source: "editor")

      render_inline(Versions::ContentHistoryComponent.new(content_item: @item, editable: true))
      assert_selector "button", text: "Roll back to here", visible: :all, count: 1

      render_inline(component)
      assert_no_selector "button", text: "Roll back to here", visible: :all
    end
  end
end
