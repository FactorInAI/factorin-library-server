# frozen_string_literal: true

require "test_helper"

# One icon, drawn the same way in the tree and on the file's own page. The
# order of its answers is the whole of the component, so it is what this
# tests: which one wins when more than one is true. What a host marks on a
# file (the :content_items_icon_component hook) is the host's to test.
class ContentItems::IconComponentTest < ViewComponent::TestCase
  def draw(filename: "Notes.md", **args)
    render_inline ContentItems::IconComponent.new(filename: filename, **args)
  end

  def icon_name
    page.find("svg[data-icon]")["data-icon"]
  end

  test "a file at rest wears its kind's document" do
    draw(kind: "note")

    assert_equal "file", icon_name
    assert_selector "svg.text-info"
  end

  test "content waiting on somebody wears the document with a mark" do
    draw(kind: "note", ai_status: "unaccepted")

    assert_equal "file-check", icon_name
  end

  # What needs doing outranks what a file is: a changed skill is marked, not
  # drawn as its folder.
  test "a mark outranks the folder" do
    draw(filename: "summarize-thread", folder: true, kind: "skill", ai_status: "unaccepted")

    assert_equal "file-check", icon_name
  end

  # An attachment's identity is its file type, so ContentKind gives it no
  # sprite and it keeps the extension icon — as does anything with no kind at
  # all, which is what a skill's support file is here.
  test "a kind with no document of its own falls to the extension icon" do
    draw(filename: "diagram.png", kind: "attachment")

    assert_equal "image", icon_name
  end

  test "no kind at all falls to the extension icon too" do
    draw(filename: "run.py")

    assert_equal "code", icon_name
  end

  # A library file wears no extension hue: an attachment among notes and
  # prompts, a skill's support file among its siblings.
  test "a library file goes graphite, and a file from elsewhere keeps its hue" do
    draw(filename: "run.py", mono: true)
    assert_selector "svg.text-disabled-foreground"

    draw(filename: "diagram.png", kind: "attachment")
    assert_selector "svg.text-disabled-foreground"
  end

  # A folder has no extension to fall back on, so it says what it is: a place.
  test "a folder is a graphite folder" do
    draw(filename: "Research", folder: true)

    assert_selector "svg[data-icon='folder'].text-disabled-foreground"
    assert_no_selector "svg[data-icon='folder'].text-info"
  end

  # A skill is a folder that is also a thing you open and run, so it wears the
  # blue every content item's icon wears — the same answer the tree's chevron
  # gives.
  test "a skill folder is a blue folder" do
    draw(filename: "summarize-thread", folder: true, kind: "skill")

    assert_selector "svg[data-icon='folder'].text-info"
    assert_selector "svg[data-icon]", count: 1
  end

  test "an index row draws its own icon" do
    row = Struct.new(:name, :ai_status).new("Plan.md", "unaccepted")
    render_inline ContentItems::IconComponent.for_index(row, kind: :note)

    assert_equal "file-check", icon_name
  end

  test "a skill's index row draws a folder" do
    row = Struct.new(:name, :ai_status).new("summarize-thread", nil)
    render_inline ContentItems::IconComponent.for_index(row, kind: :skill)

    assert_selector "svg[data-icon='folder'].text-info"
  end

  # Every answer is the same box: the icon size in ems of the row's text. One
  # that set a text or box size of its own would draw larger or smaller than
  # its neighbors in the same list.
  test "every answer draws at the icon size of the row, and sets none of its own" do
    [
      {kind: "note"}, {kind: "attachment", filename: "photo.jpg"}, {filename: "app.rb"},
      {folder: true}, {folder: true, kind: "skill"},
      {kind: "note", ai_status: "unaccepted"}
    ].each do |args|
      draw(**args)

      assert_selector "svg.size-\\(--icon-size\\)", count: 1
      assert_no_selector "[class*='text-body'], [class*='text-label'], [class~='size-3'], [class~='size-4']"
    end
  end
end
