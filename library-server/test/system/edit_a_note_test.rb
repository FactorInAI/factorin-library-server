require "application_system_test_case"

# The library server's web UI, end to end in a browser: sign in, open a note
# and edit it. The editor is CodeMirror, pinned in the engine's import map and
# vendored, so a broken pin or a script fetched from a CDN (which this offline
# suite cannot reach) leaves no editor to type into, and this fails.
class EditANoteTest < ApplicationSystemTestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Field notes", owner: @owner)
    create_note!(library: @library, name: "Plan", body: "First draft", user: @owner)
    @note = ContentItem.find_by!(library: @library, name: "Plan.md")
  end

  test "a member signs in, opens a note and edits it" do
    sign_in_through_the_page(@owner)

    visit library_item_path(@library.slug, @note.path)
    assert_selector ".cm-content", text: "First draft"

    click_link "Edit", exact: true
    editor = find(".cm-content[contenteditable='true']")
    editor.click
    # Select all is Cmd-A on a Mac and Ctrl-A elsewhere.
    editor.send_keys([RUBY_PLATFORM.include?("darwin") ? :command : :control, "a"], :backspace, "Edited in a browser")
    find("button[form='content_item_form']", text: "Save").click

    assert_no_selector ".cm-content[contenteditable='true']"
    assert_selector ".cm-content", text: "Edited in a browser"
    # The editor ends a saved document with a newline, as a text file does.
    assert_equal "Edited in a browser", @note.reload.current_payload["body"].chomp
  end

  # Across signing in, reading and editing, every request the browser made,
  # including those a module or a stylesheet makes in turn (an import, an
  # @import, a font), went to this server. A request elsewhere would also have
  # failed, since the browser resolves no other host (ApplicationSystemTestCase).
  test "no page asks another host for anything" do
    requested_urls
    sign_in_through_the_page(@owner)
    visit library_item_path(@library.slug, @note.path)
    assert_selector ".cm-content", text: "First draft"
    click_link "Edit", exact: true
    assert_selector ".cm-content[contenteditable='true']"

    requested = requested_urls.grep(%r{\Ahttps?://}).map { URI(it) }
    assert_not_empty requested, "the performance log recorded the page's requests"
    foreign = requested.reject { it.host == URI(current_url).host }
    assert_empty foreign.map(&:to_s).uniq, "every request is served by this server"
  end
end
