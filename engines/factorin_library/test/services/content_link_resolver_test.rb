require "test_helper"

# Tests for the unified content link resolver. Covers the library's single
# namespace (folders + content items, with a skill being a kind-"skill"
# folder), the three Obsidian path modes (absolute from library root, relative
# to origin, bare leaf), and cross-library boundary enforcement.
class ContentLinkResolverTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Linked", owner: @user)

    # Library-level prompts, both living at the library root.
    @account_prompt = create_prompt!(library: @library, name: "Test Prompt One.md", user: @user).content_item
    @sibling_prompt = create_prompt!(library: @library, name: "Public Prompt 2.md", user: @user).content_item

    # A note nested two folders deep.
    tasks = create_folder!(library: @library, name: "tasks")
    open = create_folder!(library: @library, name: "open", parent: tasks)
    @nested_note = create_note!(library: @library, folder: open, name: "Test Task One.md", user: @user).content_item

    # Skills are folders (kind: "skill"), at the library root.
    @skill_with_files = create_skill!(library: @library, name: "data-analysis", user: @user)
    SkillFileManager.add_file!(skill_id: @skill_with_files.id, directory: "scripts/", filename: "analyze.py",
      body: "print('analyzed')", user: @user)

    # Another library, with a prompt of its own.
    @other_owner = create_user!("other")
    @other_library = create_library!(name: "Elsewhere", owner: @other_owner)
    @other_prompt = create_prompt!(library: @other_library, name: "Public Prompt.md", user: @other_owner).content_item
  end

  # ── Absolute paths from the library root ────────────────────────────────────

  test "resolves absolute root-level prompt path" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/Test Prompt One.md"
    )
    assert_equal "prompt", result[:kind]
    assert_equal @account_prompt.id, result[:content_item].id
  end

  test "resolves a nested note by its absolute folder path" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/tasks/open/Test Task One.md"
    )
    assert_equal "note", result[:kind]
    assert_equal @nested_note.id, result[:content_item].id
  end

  test "resolves a library-root-relative path with no leading slash" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "tasks/open/Test Task One.md"
    )
    assert_equal @nested_note.id, result[:content_item].id
  end

  # Folder paths are matched case-insensitively, so a synced library that
  # capitalizes segments still resolves.
  test "resolves a nested note with capitalized folder segments" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/Tasks/Open/Test Task One.md"
    )
    assert_equal @nested_note.id, result[:content_item].id
  end

  test "a path through the wrong folder does not fall back to the item's real folder" do
    # Unlike the bare-leaf case, a multi-segment path is resolved literally —
    # there is no folder-agnostic fallback once a path names a folder.
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/tasks/closed/Test Task One.md"
    )
  end

  test "rejects relative path that escapes the library root" do
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "../../../etc/passwd"
    )
  end

  # ── Relative paths from origin ───────────────────────────────────────────

  test "resolves sibling item via ./ relative path" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "./Public Prompt 2.md"
    )
    assert_equal @sibling_prompt.id, result[:content_item].id
  end

  test "resolves an item above the origin via ../ relative path" do
    result = ContentLinkResolver.lookup(
      origin: @nested_note,
      link_target_path: "../../Test Prompt One.md"
    )
    assert_equal @account_prompt.id, result[:content_item].id
  end

  # ── Bare leaf names (wikilink-style) ─────────────────────────────────────

  test "leaf-only link finds an item anywhere in the library by basename" do
    system_folder = create_folder!(library: @library, name: "System")
    nested = create_prompt!(library: @library, folder: system_folder, name: "Unique Leaf.md", body: "b", user: @user).content_item

    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "Unique Leaf.md"
    )
    assert_equal nested.id, result[:content_item].id
  end

  test "leaf-only link finds a skill folder by its name" do
    result = ContentLinkResolver.lookup_from_library(
      library: @library,
      link_target_path: "data-analysis"
    )
    assert_equal "skill", result[:kind]
    assert_equal @skill_with_files.id, result[:folder].id
  end

  # ── Skills ───────────────────────────────────────────────────────────────

  test "resolves skill via absolute path to its folder" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/data-analysis"
    )
    assert_equal "skill", result[:kind]
    assert_equal @skill_with_files.id, result[:folder].id
    assert_nil result[:content_item]
    assert_nil result[:file_path]
  end

  test "resolves skill via its SKILL.md path" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/data-analysis/SKILL.md"
    )
    assert_equal "skill", result[:kind]
    assert_equal @skill_with_files.id, result[:folder].id
  end

  test "resolves a skill support file as skill_file kind" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/data-analysis/scripts/analyze.py"
    )
    assert_equal "skill_file", result[:kind]
    assert_equal "scripts/analyze.py", result[:file_path]
    assert_equal @skill_with_files.id, result[:folder].id
  end

  test "multi-segment path without a leading slash falls back to the library root from a nested origin" do
    # "data-analysis/SKILL.md" is not under the note's folder (tasks/open/),
    # so it is read from the library root, as Obsidian writes such a path.
    found = ContentLinkResolver.resolution(origin: @nested_note, link_target_path: "data-analysis/SKILL.md")
    assert_equal "skill", found.result[:kind]
    assert_equal @skill_with_files.id, found.result[:folder].id
    assert_equal :root, found.route
  end

  test "multi-segment path without a leading slash is read from the origin's folder first, as markdown reads it" do
    # tasks/open/open/Plan.md from the note's folder, and open/Plan.md from
    # the root: both readings find a file, and the standard one wins.
    under = create_folder!(library: @library, name: "open", parent: @nested_note.folder)
    beside = create_note!(library: @library, folder: under, name: "Plan.md", user: @user).content_item
    at_root = create_note!(library: @library, folder: create_folder!(library: @library, name: "open"), name: "Plan.md", user: @user).content_item

    found = ContentLinkResolver.resolution(origin: @nested_note, link_target_path: "open/Plan.md")
    assert_equal beside.id, found.result[:content_item].id
    assert_equal :path, found.route

    assert_equal at_root.id, ContentLinkResolver.lookup(origin: @nested_note, link_target_path: "/open/Plan.md")[:content_item].id
  end

  test "the route says how a link was read" do
    route = ->(path) { ContentLinkResolver.resolution(origin: @nested_note, link_target_path: path)&.route }

    assert_equal :path, route.call("/tasks/open/Test Task One.md")
    assert_equal :path, route.call("./Test Task One.md")
    assert_equal :path, route.call("Test Task One.md")
    assert_equal :name, route.call("Test Prompt One.md")
    assert_equal :root, route.call("tasks/open/Test Task One.md")
  end

  # ── Library boundary enforcement ─────────────────────────────────────────

  test "cross-library absolute link is rejected" do
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/#{@other_library.slug}/Public Prompt.md"
    ), "links into another library must not resolve"
    # Sanity: the prompt exists, just in a different library.
    assert_equal @other_library.id, @other_prompt.library.id
  end

  # ── URL decoding ──────────────────────────────────────────────────────────

  test "URL-encoded spaces in link_target_path are decoded before lookup" do
    result = ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/Test%20Prompt%20One.md"
    )
    assert_equal "prompt", result[:kind]
    assert_equal @account_prompt.id, result[:content_item].id
  end

  # ── Edge cases ───────────────────────────────────────────────────────────

  test "external URLs are not resolved" do
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "https://example.com/foo"
    )
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "mailto:x@y.com"
    )
  end

  test "empty link target returns nil" do
    assert_nil ContentLinkResolver.lookup(origin: @account_prompt, link_target_path: "")
    assert_nil ContentLinkResolver.lookup(origin: @account_prompt, link_target_path: "   ")
  end

  test "unresolvable path returns nil" do
    assert_nil ContentLinkResolver.lookup(
      origin: @account_prompt,
      link_target_path: "/does-not-exist.md"
    )
  end

  # ── Library-anchored resolution (no origin) ──────────────────────────────
  #
  # lookup_from_library is the entry point for ephemeral text that belongs to no
  # content item. A host also falls back to it when an origin-anchored lookup
  # misses. With no origin, the library itself supplies the scope, so absolute
  # and library-root-relative paths resolve directly.

  test "lookup_from_library resolves library-scoped prompt with no origin" do
    result = ContentLinkResolver.lookup_from_library(
      library: @library,
      link_target_path: "/Test Prompt One.md"
    )
    assert_equal "prompt", result[:kind]
    assert_equal @account_prompt.id, result[:content_item].id
  end

  test "lookup_from_library resolves a library-root-relative path with no leading slash" do
    result = ContentLinkResolver.lookup_from_library(
      library: @library,
      link_target_path: "tasks/open/Test Task One.md"
    )
    assert_equal @nested_note.id, result[:content_item].id
  end

  test "lookup_from_library enforces the library boundary" do
    assert_nil ContentLinkResolver.lookup_from_library(
      library: @library,
      link_target_path: "/#{@other_library.slug}/Public Prompt.md"
    )
  end

  test "lookup_from_library returns nil for unresolvable path" do
    assert_nil ContentLinkResolver.lookup_from_library(
      library: @library,
      link_target_path: "/does-not-exist.md"
    )
  end

  # ── library_relative_path ─────────────────────────────────────────────

  test "library_relative_path is the item's computed folder-plus-name path" do
    assert_equal "tasks/open/Test Task One.md", ContentLinkResolver.library_relative_path(@nested_note)
    assert_equal "Test Prompt One.md", ContentLinkResolver.library_relative_path(@account_prompt)
  end

  # ── app_url (linkable twin of the library path) ────────────────────────────

  test "app_url is served from the host the engine is told to print" do
    with_app_host("library.example.test") do
      assert_equal "https://library.example.test/#{@library.slug}/tasks/open/Test%20Task%20One.md",
        ContentLinkResolver.app_url(@nested_note)
    end
  end

  test "app_url is nil where there is no host" do
    with_app_host(nil) do
      assert_nil ContentLinkResolver.app_url(@nested_note)
    end
  end

  test "app_url is nil for nothing at all" do
    with_app_host("library.example.test") do
      assert_nil ContentLinkResolver.app_url(nil)
    end
  end

  # A skill folder addresses like everything else — its path is its URL — so
  # the folder half of the library gets a link out of this too.
  test "app_url gives a skill folder its own page" do
    with_app_host("library.example.test") do
      assert_equal "/#{@library.slug}/#{@skill_with_files.path}",
        URI.parse(ContentLinkResolver.app_url(@skill_with_files)).path
    end
  end

  # The kind is not part of the address, which is the whole point: converting a
  # note to a prompt must not move its page.
  test "app_url does not change when an item changes kind" do
    with_app_host("library.example.test") do
      before = ContentLinkResolver.app_url(@nested_note)
      @nested_note.kind = "prompt"
      assert_equal before, ContentLinkResolver.app_url(@nested_note)
    end
  end

  # A host hands clients these paths and takes them back, so the two halves
  # have to agree.
  test "library_relative_path round-trips through lookup_from_library" do
    [@nested_note, @account_prompt].each do |item|
      path = ContentLinkResolver.library_relative_path(item)
      result = ContentLinkResolver.lookup_from_library(library: @library, link_target_path: path)
      assert_equal item.id, result&.dig(:content_item)&.id,
        "#{path.inspect} did not resolve back to its own item"
    end
  end

  test "a skill folder's library_relative_path round-trips through lookup_from_library" do
    path = ContentLinkResolver.library_relative_path(@skill_with_files)
    result = ContentLinkResolver.lookup_from_library(library: @library, link_target_path: path)
    assert_equal @skill_with_files.id, result&.dig(:folder)&.id
  end

  private

  # FactorinLibrary.config.app_host set to `host` for the length of the
  # block, and put back after.
  def with_app_host(host)
    original = FactorinLibrary.config.app_host
    FactorinLibrary.config.app_host = host
    yield
  ensure
    FactorinLibrary.config.app_host = original
  end
end
