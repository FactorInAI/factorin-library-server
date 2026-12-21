require "test_helper"

module Versions
  # One version in a content item's history: what was done and through what,
  # who did it, the rollback where the viewer may write, and the diff.
  class RowComponentTest < ViewComponent::TestCase
    VersionStub = Struct.new(:source, :version_number, :rollback_version_number)

    def verb_for(source:, version_number: 2, rollback_version_number: nil)
      Versions::RowComponent.new(version: VersionStub.new(source, version_number, rollback_version_number)).verb
    end

    def paths = Rails.application.routes.url_helpers

    setup do
      @user = create_user!("author")
      # Named, because a host's login need not be.
      @user.update!(name: "Ada Lovelace")
      @library = create_library!(name: "Row Orchard", owner: @user)
      @note = create_note!(library: @library, name: "Plan.md", body: "first", user: @user, source: "editor")
      NoteManager.update!(item_id: @note.id, body: "second", user: @user, source: "editor")
      @item = @note.item
      @first, @current = @item.versions.order(:version_number).to_a
    end

    # A seeded version gets no verb of its own; it reads like any other change.
    test "a seeded version reads as the ordinary 'Changed'" do
      assert_equal "Changed", verb_for(source: "copy_sync")
    end

    test "the first version is 'Created' whatever its source" do
      assert_equal "Created", verb_for(source: "copy_sync", version_number: 1)
      assert_equal "Created", verb_for(source: "git", version_number: 1)
    end

    test "an edit is 'Edited' whatever it was typed into" do
      %w[editor mcp api drive].each do |source|
        assert_equal "Edited", verb_for(source: source), "Expected '#{source}' to read as an edit"
      end
    end

    test "a sync from Git is 'Synced'" do
      assert_equal "Synced", verb_for(source: "git")
    end

    test "an upload is 'Uploaded' and a rollback 'Rolled back'" do
      assert_equal "Uploaded", verb_for(source: "upload")
      assert_equal "Rolled back", verb_for(source: "rollback")
    end

    test "a source with no verb of its own falls back to 'Changed'" do
      assert_equal "Changed", verb_for(source: "system")
    end

    test "rolled_back_from_version_number reads the rollback column for rollback versions" do
      component = Versions::RowComponent.new(version: VersionStub.new("rollback", 4, 3))
      assert_equal 3, component.rolled_back_from_version_number
    end

    test "rolled_back_from_version_number is nil for non-rollback versions" do
      component = Versions::RowComponent.new(version: VersionStub.new("editor", 4, 3))
      assert_nil component.rolled_back_from_version_number
    end

    test "an earlier version offers the rollback to a viewer who may write" do
      render_inline(Versions::RowComponent.new(version: @first, editable: true))

      path = paths.library_rollback_content_item_version_path(library_slug: @library.slug,
        content_item_id: @item.id, version_number: @first.version_number)
      assert_selector "form[action='#{path}'] button", text: "Roll back to here", visible: :all
      assert_selector "span[title='Roll back to v1']", text: "v1"
    end

    test "the current version is never offered as a rollback" do
      render_inline(Versions::RowComponent.new(version: @current, editable: true))

      assert_no_selector "form", visible: :all
      assert_selector "span", text: "v2"
    end

    test "a viewer who may not write is offered no rollback" do
      render_inline(Versions::RowComponent.new(version: @first))

      assert_no_selector "form", visible: :all
      assert_no_text "Roll back to here"
    end

    # The library keeps no pictures of people: the author's mark is the first
    # letter of their name.
    test "the author is named beside the initial of their name" do
      render_inline(Versions::RowComponent.new(version: @current))

      assert_selector "span[aria-hidden=true][title='Ada Lovelace']", text: "A"
      assert_text "by Ada Lovelace"
      assert_no_selector "img"
      assert_text "Edited via"
      assert_selector "span.rounded-full", text: @current.source_label
    end

    test "a version nobody signed reads as the system's" do
      @first.update_columns(user_id: nil)
      render_inline(Versions::RowComponent.new(version: @first.reload))

      assert_text "System"
      assert_no_text "by "
    end

    # A version that arrived after it was written (WrittenAt) says when it
    # was; one written here says nothing more than its time.
    test "a version written before it arrived says when" do
      @first.update_columns(written_at: Time.utc(2021, 3, 3, 12))
      render_inline(Versions::RowComponent.new(version: @first.reload))
      assert_text "Written March 3, 2021"

      render_inline(Versions::RowComponent.new(version: @current))
      assert_no_text "Written"
    end

    test "a version with a diff offers to show it, from the version's own diff path" do
      @current.update_columns(diff: "-first\n+second\n")
      render_inline(Versions::RowComponent.new(version: @current.reload))

      path = paths.library_diff_content_item_version_path(library_slug: @library.slug,
        content_item_id: @item.id, version_number: @current.version_number)
      assert_equal path, Versions::RowComponent.diff_path(@current)
      assert_selector "button[data-action='resource-viewer#fetchDiff'][data-resource-viewer-diff-url-param='#{path}']",
        text: "View changes"
    end

    test "a version with no diff offers none" do
      @first.update_columns(diff: nil)
      render_inline(Versions::RowComponent.new(version: @first.reload))

      assert_no_selector "button", text: "View changes"
    end

    test "a version's message is drawn under the row" do
      @current.update_columns(message: "Tightened the plan")
      render_inline(Versions::RowComponent.new(version: @current.reload))

      assert_selector "div.whitespace-pre-line", text: "Tightened the plan"
    end
  end
end
