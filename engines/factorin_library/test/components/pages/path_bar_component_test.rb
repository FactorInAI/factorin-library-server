# frozen_string_literal: true

require "test_helper"

# The bar names the file you are looking at, so it has to say the same things
# about it the sidebar row does. Knowing only the extension, it would show a
# note an agent had just rewritten as untouched on its own page, next to a
# sidebar row saying otherwise. A host's own badges are the host's to test.
class Pages::PathBarComponentTest < ViewComponent::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Path bars", owner: @owner)
  end

  test "a file an agent changed carries the mark, on its own page as in the tree" do
    note = create_note!(library: @library, name: "Rewritten.md", body: "one", user: @owner)
    ContentVersionImporter.call(content_item: note.item, payload: {"body" => "two"}, user: @owner, source: "mcp")

    render_inline Pages::PathBarComponent.new(file_path: "Rewritten.md", item: note.item.reload)

    assert_selector "svg[data-icon='file-check']"
  end

  test "a note at rest wears its kind's document rather than an extension icon" do
    note = create_note!(library: @library, name: "Calm.md", body: "one", user: @owner)

    render_inline Pages::PathBarComponent.new(file_path: "Calm.md", item: note.item)

    assert_selector "svg[data-icon='file']"
  end

  # A file kept somewhere other than the library has no row; the bar falls
  # back to what it always drew.
  test "a file with no content item behind it keeps the extension icon" do
    render_inline Pages::PathBarComponent.new(file_path: "src/main.js")

    assert_selector "svg[data-icon='code']"
  end

  test "a skill's bar wears the skill's folder" do
    render_inline Pages::PathBarComponent.new(file_path: "ledger/", folder: true, kind: "skill")

    assert_selector "svg[data-icon='folder'].text-info"
  end

  # The bar truncates from the left, which it does by making the box RTL. That
  # makes the Unicode bidi algorithm reorder the path: a leading digit is a
  # number, not a letter, so "0 Tasks/a.md" would draw as "Tasks/a.md 0" —
  # visually only, which makes it hard to see. The isolate is load-bearing and
  # renders nothing, so this is the only place it can be noticed before it is
  # tidied away again.
  test "the path is isolated from the bar's right-to-left truncation" do
    render_inline Pages::PathBarComponent.new(file_path: "0 Tasks/Add interactive chat.md")

    assert_selector "bdi[dir=ltr]", text: "0 Tasks/Add interactive chat.md"
    assert_selector "[style*='direction: rtl'] bdi[dir=ltr]"
  end

  # A host redraws the icon in place by this id when something it marks on
  # the icon changes.
  test "a saved item's icon carries the id a host replaces it by" do
    note = create_note!(library: @library, name: "Home.md", body: "one", user: @owner)

    render_inline Pages::PathBarComponent.new(file_path: "Home.md", item: note.item)

    assert_selector "##{Pages::PathBarComponent.icon_dom_id(note.item)} svg[data-icon='file']"
  end

  test "a badge sits after the path, and the size and actions where they always were" do
    render_inline Pages::PathBarComponent.new(file_path: "diagram.png", file_size: 2048) do |bar|
      bar.with_badge { "Pinned" }
      bar.with_actions { "Act on it" }
    end

    assert_selector "[data-path-bar] bdi", text: "diagram.png"
    assert_text "Pinned"
    assert_text "(2 KB)"
    assert_text "Act on it"
  end
end
