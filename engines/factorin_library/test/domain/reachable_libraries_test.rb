# frozen_string_literal: true

require "test_helper"

# The one definition of which libraries a person can reach. Every surface a
# host draws a library on reads this, so what it answers is what they all
# agree on.
#
# The world, built here: @user is an admin of two libraries, Acme and Orchard
# (@company and @library). @other owns a library of their own (@theirs) and
# is not a member of Orchard until a test makes them one. Orchard holds:
#
#   Note.md                       a note at the library root
#   tasks/open/Task.md
#   data-analysis/Guide.md
#   data-analysis/scripts/analyze.md
#   data-analysis/references/
#   github-search/Search.md
class ReachableLibrariesTest < ActiveSupport::TestCase
  setup do
    @admin = create_user!("admin")
    @company = create_library!(name: "Acme Reach", owner: @admin)
    @library = create_library!(name: "Orchard Reach", owner: @admin)
    @user = create_user!("member")
    add_member!(@company, @user, role: "admin")
    add_member!(@library, @user, role: "admin")
    @reachable = ReachableLibraries.for(@user)

    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    @analysis = create_folder!(library: @library, name: "data-analysis")
    @scripts = create_folder!(library: @library, parent: @analysis, name: "scripts")
    @references = create_folder!(library: @library, parent: @analysis, name: "references")
    @search = create_folder!(library: @library, name: "github-search")

    @note = create_note!(library: @library, name: "Note.md", user: @admin).item
    @task = create_note!(library: @library, folder: @open, name: "Task.md", user: @admin).item
    @guide = create_note!(library: @library, folder: @analysis, name: "Guide.md", user: @admin).item
    @analyze = create_note!(library: @library, folder: @scripts, name: "analyze.md", user: @admin).item
    @search_note = create_note!(library: @library, folder: @search, name: "Search.md", user: @admin).item

    @other = create_user!("other")
    @theirs = create_library!(name: "Their Reach", owner: @other)
    @their_folder = create_folder!(library: @theirs, name: "their-folder")
    @their_note = create_note!(library: @theirs, folder: @their_folder, name: "Theirs.md", user: @other).item
  end

  test "libraries are every membership, by name" do
    assert_equal [@company, @library], @reachable.libraries.to_a
  end

  test "ids is a subquery, not a pluck" do
    assert_kind_of ActiveRecord::Relation, @reachable.ids
    assert_equal @user.libraries.map(&:id).sort, Library.where(id: @reachable.ids).pluck(:id).sort
  end

  test "find! resolves a slug regardless of case" do
    assert_equal @library, @reachable.find!(@library.slug.upcase)
  end

  test "find! refuses a library the person cannot reach, naming the ones they can" do
    error = assert_raises(ReachableLibraries::NotAMemberError) { @reachable.find!(@theirs.slug) }
    assert_kind_of ActiveRecord::RecordNotFound, error
    assert_includes error.message, @theirs.slug, "names the library that was asked for"
    assert_includes error.message, @library.slug
    assert_includes error.message, @company.slug
    refute_includes @reachable.describe, @theirs.slug,
      "an unreachable library must not be offered as one of the alternatives"
  end

  test "one is the library when exactly one is reachable, else nil" do
    invited = create_user!("invited")
    add_member!(@library, invited)

    assert_nil @reachable.one
    assert_equal @library, ReachableLibraries.for(invited).one
  end

  test "writable? follows the library's read_only?" do
    assert @reachable.writable?(@library)
    @library.stub(:read_only?, true) { refute @reachable.writable?(@library) }
  end

  test "rows and lines carry the name, the slug and writability" do
    row = @reachable.rows.first
    assert_equal @company, row[:library]
    assert_equal({name: @company.name, slug: @company.slug, writable: true, whole: true,
      readable_folders: [], writable_folders: []}, row.except(:library))
    assert_equal "#{@company.name} (library: #{@company.slug}, read and write)", @reachable.lines.first
  end

  # ── Custom members ──────────────────────────────────────────────────────
  # @other is not a member of @library; a custom membership with a
  # LibraryGrant on the data-analysis folder puts that library on their
  # shelf, and nothing outside the granted subtree with it.

  test "ids and libraries include a custom member's library, which is not whole" do
    custom = custom_with(@analysis)

    assert_includes Library.where(id: custom.ids).pluck(:id), @library.id
    assert_includes custom.libraries.to_a, @library
    assert_includes Library.where(id: custom.member_ids).pluck(:id), @library.id
    refute_includes Library.where(id: custom.whole_ids).pluck(:id), @library.id
    assert_includes Library.where(id: custom.whole_ids).pluck(:id), @theirs.id
  end

  test "a custom member is a member who does not reach the whole library or write it" do
    custom = custom_with(@analysis)

    assert custom.member?(@library)
    assert custom.reaches?(@library)
    refute custom.whole?(@library)
    refute custom.writable?(@library), "a grant does not make the library writable"
    row = custom.rows.find { |r| r[:library] == @library }
    assert_equal false, row[:writable]
    assert_equal false, row[:whole]
    assert_equal [@analysis], row[:readable_folders]
    assert_empty row[:writable_folders]
    assert_includes custom.lines.join("\n"),
      "library: #{@library.slug}, only the folders granted to you: #{@analysis.path})"
  end

  test "the shelf names the folders a grant lets a custom member write in" do
    custom = custom_with(@analysis, role: "editor")

    row = custom.rows.find { |r| r[:library] == @library }
    assert_equal [@analysis], row[:readable_folders]
    assert_equal [@analysis], row[:writable_folders]
    assert_includes custom.lines.join("\n"),
      "only the folders granted to you: #{@analysis.path}; you can write in #{@analysis.path} (folder_id: #{@analysis.id}))"
  end

  test "a viewer with an editor grant reads the whole library and writes in the granted folder" do
    folder = @tasks
    grant_on(folder, role: "editor", library_role: "viewer")
    viewer = ReachableLibraries.for(@other)

    assert viewer.whole?(@library)
    refute viewer.writable?(@library), "the write is decided per row, not library-wide"
    assert_includes viewer.folders, @search
    assert_includes viewer.content_items, @note
    assert_equal [folder.id], viewer.tree_writable_root_ids(@library)
    row = viewer.rows.find { |r| r[:library] == @library }
    assert_equal({whole: true, writable: false, readable_folders: [], writable_folders: [folder]},
      row.slice(:whole, :writable, :readable_folders, :writable_folders))
    assert_includes viewer.lines.join("\n"),
      "library: #{@library.slug}, read-only, except the folder #{folder.path} (folder_id: #{folder.id}), which you can write in)"
  end

  test "folders holds only the granted folder and its descendants" do
    custom = custom_with(@analysis)

    granted = custom.folders.where(library_id: @library.id)
    expected = [@analysis, @scripts, @references]
    assert_equal expected.map(&:id).sort, granted.pluck(:id).sort
    refute_includes granted, @tasks
    refute_includes granted, @search
  end

  test "a grant on a child folder does not reach its parent or siblings" do
    custom = custom_with(@scripts)

    assert_equal [@scripts.id], custom.folders.where(library_id: @library.id).pluck(:id)
  end

  test "a custom member keeps the whole of the libraries they reach whole" do
    custom = custom_with(@analysis)

    assert_includes custom.folders, @their_folder
    assert_includes custom.content_items, @their_note
  end

  test "content_items holds only the items under a grant" do
    custom = custom_with(@analysis)

    items = custom.content_items.where(library_id: @library.id)
    assert_includes items, @guide
    assert_includes items, @analyze, "an item in a descendant folder is under the grant"
    refute_includes items, @search_note, "a sibling folder's item is not"
    refute_includes items, @task
    refute_includes items, @note, "an item at the library root is a whole member's, never a custom member's"
  end

  # Left with nothing, which is what removing somebody's last folder does:
  # still a member, with the library on their shelf and nothing in it.
  test "a custom member with no grant reaches the library and nothing in it" do
    grant = grant_on(@analysis)
    custom = ReachableLibraries.for(@other)

    grant.destroy!

    assert custom.member?(@library)
    assert_equal @library, custom.find!(@library.slug)
    assert_empty custom.folders.where(library_id: @library.id)
    assert_empty custom.content_items.where(library_id: @library.id)
    assert_includes custom.lines.join("\n"), "only the folders granted to you: none yet"
  end

  test "somebody with no membership reaches nothing, whatever the library holds" do
    stranger = ReachableLibraries.for(create_user!("stranger"))

    refute stranger.member?(@library)
    refute stranger.reaches?(@library)
    refute stranger.whole?(@library)
    refute stranger.writable?(@library)
    assert_empty stranger.folders.where(library_id: @library.id)
    assert_empty stranger.content_items.where(library_id: @library.id)
    assert_empty stranger.tree_writable_root_ids(@library)
    assert_raises(ReachableLibraries::NotAMemberError) { stranger.find!(@library.slug) }
  end

  test "a removed membership takes the library off the shelf" do
    grant = grant_on(@tasks)
    custom = ReachableLibraries.for(@other)
    assert_includes custom.folders, @tasks

    grant.library_membership.destroy!

    refute_includes custom.libraries, @library
    assert_empty custom.folders.where(library_id: @library.id)
  end

  test "the tree's write scope is nil for a role that writes, and otherwise the folders granted at editor or above" do
    readable = @analysis
    writable = @tasks
    grant_on(readable)
    grant_on(writable, role: "editor")
    custom = ReachableLibraries.for(@other)

    assert_nil @reachable.tree_writable_root_ids(@library)
    assert_equal [writable.id], custom.tree_writable_root_ids(@library)
    assert_equal [writable, @open].map(&:id).sort, custom.writable_folders(@library).pluck(:id).sort

    @library.stub(:read_only?, true) do
      assert_equal [], custom.tree_writable_root_ids(@library), "a closed library writes nowhere"
      assert_empty custom.writable_folders(@library)
    end
  end

  test "a plain viewer writes nowhere" do
    add_member!(@library, @other, role: "viewer")
    viewer = ReachableLibraries.for(@other)

    assert_equal [], viewer.tree_writable_root_ids(@library)
    assert_empty viewer.writable_folders(@library)
  end

  # A "%" or "_" in a folder name is only ever itself: the subtree is compared
  # by prefix, not by pattern.
  test "a granted folder's name is never a pattern" do
    granted = create_folder!(library: @library, name: "a_b")
    lookalike = create_folder!(library: @library, name: "axb")
    inside = create_folder!(library: @library, parent: lookalike, name: "Inside")
    grant_on(granted)

    reached = ReachableLibraries.for(@other).folders.where(library_id: @library.id)
    assert_includes reached, granted
    refute_includes reached, lookalike
    refute_includes reached, inside
  end

  # A host's library home and kind index pages list through this.
  test "index_rows is the library's rows for a whole member and the reachable rows for a custom member" do
    rows = NoteIndex.where(library: @library)
    assert_equal rows.to_a.sort_by(&:id), @reachable.index_rows(rows, @library).to_a.sort_by(&:id)

    custom_rows = custom_with(@open).index_rows(rows, @library)
    assert_includes custom_rows, NoteIndex.find_by!(content_item_id: @task.id)
    assert_not_includes custom_rows, NoteIndex.find_by!(content_item_id: @note.id)
  end

  # The skill's index row is written as the indexer would write it, so the
  # case needs no SKILL.md (and none of what indexing one still waits on).
  test "index_rows keys a skill index by its folder" do
    skill = create_folder!(library: @library, name: "summarize", kind: "skill")
    SkillIndex.create!(folder: skill, library: @library, name: skill.name, path: skill.path, description: "d")
    rows = SkillIndex.where(library: @library)
    assert_equal [skill.id], @reachable.index_rows(rows, @library, by: :folder_id).pluck(:folder_id)

    custom_rows = custom_with(@open).index_rows(rows, @library, by: :folder_id)

    assert_empty custom_rows, "no skill sits under the granted folder"
  end

  private

  def grant_on(folder, role: "viewer", library_role: LibraryRole::CUSTOM)
    grant!(@other, folder, role: role, library_role: library_role)
  end

  # @other as a custom member of the folder's library with one grant.
  def custom_with(folder, role: "viewer")
    grant_on(folder, role: role)
    ReachableLibraries.for(@other)
  end
end
