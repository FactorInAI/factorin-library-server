require "test_helper"

# The page path of a library node, as a host's route for /:library_slug/*path
# would answer it. The paths are spelled out here because the engine draws no
# routes; that a host's router agrees with them is the host's to test.
class LibraryPathBuilderTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Addresses", owner: @owner)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, name: "open", parent: @tasks)
    @task = create_note!(library: @library, folder: @open, name: "Task.md").content_item
  end

  # There is one namespace and one address per thing: the library slug followed
  # by the item's own library path. No kind prefix.
  test "a nested note resolves to the library slug plus its library path" do
    assert_equal "/#{@library.slug}/tasks/open/Task.md", LibraryPathBuilder.page_path(@task, library: @library)
  end

  test "a root-level prompt resolves the same way a note does" do
    prompt = create_prompt!(library: @library, name: "Prompt.md").content_item

    assert_equal "/#{@library.slug}/Prompt.md", LibraryPathBuilder.page_path(prompt, library: @library)
  end

  # A skill's SKILL.md is an ordinary note, so it addresses like one.
  test "a file inside a skill folder addresses like the note it is" do
    skill = create_skill!(library: @library, name: "github-search")
    skill_md = skill.content_items.find_by!(name: "SKILL.md")

    assert_equal "/#{@library.slug}/github-search/SKILL.md", LibraryPathBuilder.page_path(skill_md, library: @library)
  end

  # An attachment has a page URL like every kind, since the kind is not part
  # of the address.
  test "an attachment gets a page path like every other kind" do
    attachment = create_attachment!(library: @library, folder: @tasks, name: "diagram.png").content_item

    assert_equal "/#{@library.slug}/tasks/diagram.png", LibraryPathBuilder.page_path(attachment, library: @library)
  end

  test "a folder addresses by its own path" do
    assert_equal "/#{@library.slug}/tasks/open", LibraryPathBuilder.page_path(@open, library: @library)
  end

  # The kind is not part of the address, so conversion cannot move the page.
  test "the path does not depend on the item's kind" do
    before = LibraryPathBuilder.page_path(@task, library: @library)
    @task.kind = "prompt"
    assert_equal before, LibraryPathBuilder.page_path(@task, library: @library)
  end

  # The slug and a path the caller assembled are taken as given, the way half
  # the callers hold them.
  test "a library slug and a bare path are accepted in place of records" do
    assert_equal "/#{@library.slug}/data-analysis/scripts/run.py",
      LibraryPathBuilder.page_path("data-analysis/scripts/run.py", library: @library.slug)
  end

  test "a node with no path, or no library, has no page" do
    assert_nil LibraryPathBuilder.page_path("", library: @library)
    assert_nil LibraryPathBuilder.page_path(Object.new, library: @library)
    assert_nil LibraryPathBuilder.page_path(@task, library: "")
  end

  # ─ Escaping, as a route helper escapes ─────────────────────────────────────

  # The path is a glob, so its slashes stay; everything else a path segment
  # may not carry is percent-encoded, multibyte characters by their UTF-8 bytes.
  test "a name with spaces, a hash and an accent is escaped and keeps its slashes" do
    folder = create_folder!(library: @library, name: "Plans & Ideas")
    note = create_note!(library: @library, folder: folder, name: "Week #2 café.md").content_item

    assert_equal "/#{@library.slug}/Plans%20&%20Ideas/Week%20%232%20caf%C3%A9.md",
      LibraryPathBuilder.page_path(note, library: @library)
  end

  # The slug is one segment, so a slash in it is escaped rather than kept.
  test "the slug is escaped as a single segment" do
    assert_equal "/odd%2Fslug/a%20b/c.md", LibraryPathBuilder.page_path("a b/c.md", library: "odd/slug")
  end

  # ─ Modes, params and anchors ───────────────────────────────────────────────

  test "a mode becomes the query string" do
    assert_equal "/#{@library.slug}/tasks/open/Task.md?mode=edit",
      LibraryPathBuilder.page_path(@task, library: @library, mode: :edit)
  end

  test "params join the mode, keys sorted, and nil params are dropped" do
    assert_equal "/#{@library.slug}/tasks/open/Task.md?mode=history&version=3",
      LibraryPathBuilder.page_path(@task, library: @library, version: 3, mode: "history", skipped: nil)
  end

  test "an anchor becomes the fragment, escaped" do
    assert_equal "/#{@library.slug}/tasks/open/Task.md?mode=edit#next%20steps",
      LibraryPathBuilder.page_path(@task, library: @library, mode: :edit, anchor: "next steps")
  end
end
