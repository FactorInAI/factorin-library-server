require "test_helper"

# The library's tree, as every host draws it. What a host adds to a node is
# that host's to test.
class LibraryFolderTreeBuilderTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Tree", owner: @owner)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    create_note!(library: @library, folder: @tasks, name: "Backlog.md")
    create_prompt!(library: @library, name: "Draft a reply.md")
    @github_search = create_skill!(library: @library, name: "github-search")
  end

  # Real queries only: no schema reads, no transaction bookkeeping.
  def count_queries
    count = 0
    counter = lambda do |_name, _start, _finish, _id, event|
      next if event[:cached] || event[:name] == "SCHEMA" || event[:sql].start_with?("BEGIN", "COMMIT", "ROLLBACK")
      count += 1
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end

  def tree(**options) = LibraryFolderTreeBuilder.new(library: @library, **options).build

  test "the root is the library, holding its folders" do
    root = tree

    assert_equal @library.slug, root[:name]
    assert_equal({kind: "library"}, root[:ref])
    assert_includes root[:children].map { it[:name] }, "tasks"
  end

  test "no library draws no tree" do
    assert_nil LibraryFolderTreeBuilder.new(library: nil).build
  end

  # A folder is real data: there is no synthetic notes/prompts/skills taxonomy
  # to sort around. Subfolders come before files at every level, regardless of
  # how their names would otherwise interleave.
  test "root-level folders sort before root-level files, both alphabetically" do
    create_note!(library: @library, name: "AAA Loose File.md")
    create_note!(library: @library, folder: create_folder!(library: @library, name: "zzz-folder"), name: "Nested.md")
    create_note!(library: @library, folder: create_folder!(library: @library, name: "aaa-folder"), name: "Nested.md")

    names = tree[:children].map { it[:name] }

    assert_equal ["aaa-folder", "zzz-folder"], names & ["aaa-folder", "zzz-folder"]
    assert_operator names.index("zzz-folder"), :<, names.index("AAA Loose File.md"),
      "folders sort before files regardless of name"
  end

  # Nothing is forced into a library. A skill folder is in the tree because
  # somebody made it, under the name they gave it, not because "skills" is a
  # name the system reserves.
  test "a skill folder is in the tree once somebody makes one" do
    names = -> { tree[:children].map { it[:name] } }

    assert_not_includes names.call, "library-skill"
    assert_not_includes names.call, "skills", "nothing reserves a skills/ folder"

    create_skill!(library: @library, name: "library-skill")

    assert_includes names.call, "library-skill"
  end

  test "a skill is one node holding its own files" do
    node = find_node(tree) { it[:name] == "github-search" }

    assert_equal "skill", node.dig(:ref, :kind)
    assert_equal @github_search.id, node.dig(:ref, :skill_id)
    assert_equal ["SKILL.md"], node[:children].map { it[:name] }
  end

  # ─ Kind filtering ─────────────────────────────────────────────────────────

  test "filtering costs fewer queries, never more" do
    baseline = count_queries { tree }
    one_kind = count_queries { tree(kinds: ["note"]) }
    skills_only = count_queries { tree(kinds: ["skill"]) }

    assert_operator one_kind, :<, baseline, "asking for one kind should not load three index tables"
    assert_operator skills_only, :<=, one_kind, "asking only for skills should load no index tables"
  end

  # content_type and byte_size live only on AttachmentIndex, so asking about
  # either narrows to attachments, and narrowing rides in the WHERE rather
  # than discarding rows already paid for.
  test "an attachment filter loads only the attachment index" do
    baseline = count_queries { tree }
    by_type = count_queries { tree(content_type: "image/") }
    by_size = count_queries { tree(min_bytes: 1_000) }

    assert_operator by_type, :<, baseline
    assert_operator by_size, :<, baseline
  end

  test "an empty kinds array means everything, not nothing" do
    assert_equal tree, tree(kinds: [])
  end

  # Which is why the kind filter selects over a constant rather than slicing by
  # the caller's list: Hash#slice would order by its arguments.
  test "row order does not depend on the order kinds were named" do
    assert_equal tree(kinds: %w[note prompt]), tree(kinds: %w[prompt note])
  end

  test "an unknown kind raises rather than filtering to nothing" do
    assert_raises(ArgumentError) { tree(kinds: ["bogus"]) }
  end

  test "filtering prunes a folder it empties, and only then" do
    create_folder!(library: @library, name: "empty-shelf")

    assert_includes all_names(tree), "empty-shelf"
    refute_includes all_names(tree(kinds: ["prompt"])), "empty-shelf"
  end

  # A host routes its new-file and delete paths off ref[:kind] being
  # "skill_file". The real kind rides alongside so filtering can tell a note
  # from an attachment inside a skill without disturbing that.
  test "a skill file keeps its skill_file ref kind and gains its real one" do
    create_note!(library: @library, folder: @github_search, name: "notes.md")

    node = find_node(tree) { it[:name] == "notes.md" }

    refute_nil node
    assert_equal "skill_file", node.dig(:ref, :kind)
    assert_equal "note", node.dig(:ref, :item_kind)
  end

  # ── Who is looking ──────────────────────────────────────────────────────
  # A custom member's tree is what their grants read, hung where its path
  # says; the write half follows the role each grant carries.

  def custom_tree_fixture
    @person = create_user!("person")
    @shared = create_folder!(library: @library, name: "Shared")
    @drafts = create_folder!(library: @library, parent: @shared, name: "Drafts")
    @owned = create_folder!(library: @library, name: "Owned")
    create_prompt!(library: @library, folder: @shared, name: "Brief.md")
    create_prompt!(library: @library, folder: @tasks, name: "Private.md")
  end

  def tree_for(user) = tree(view: VisibleLibrary.for(user, @library))

  def node_named(tree, name) = find_node(tree) { |node| node[:name] == name }

  test "a custom member's tree is their granted folders, hung under passages that carry a name and nothing else" do
    custom_tree_fixture
    grant!(@person, @open)
    grant!(@person, @shared)

    tree = tree_for(@person)

    assert_equal %w[Shared tasks], tree[:children].map { it[:name] }, "nothing ungranted, and no file of the library root"
    passage = node_named(tree, "tasks")
    assert passage[:passage]
    assert passage[:read_only]
    assert passage[:locked]
    assert_not passage[:accepts_children]
    assert_equal ["open"], passage[:children].map { it[:name] }, "a passage lists the way through and none of its own files"
    assert_equal "tasks/open", node_named(tree, "open").dig(:ref, :path), "one path, the library's own"
    assert_not node_named(tree, "open")[:passage]
    assert_includes all_names(tree), "Brief.md"
    assert_not_includes all_names(tree), "Private.md"
    assert_not_includes all_names(tree), "Backlog.md"
    assert_not_includes all_names(tree), "github-search"
  end

  test "a viewer grant draws its folder read-only and locked" do
    custom_tree_fixture
    grant!(@person, @shared)

    tree = tree_for(@person)

    assert tree[:read_only]
    assert tree[:locked]
    assert_not tree[:accepts_children]
    ["Shared", "Drafts"].each do |name|
      node = node_named(tree, name)
      assert node[:read_only], name
      assert node[:locked], name
      assert_not node[:deletes], name
    end
    assert_not node_named(tree, "Shared")[:accepts_children]
    assert_equal({read_only: true, locked: true, deletes: false}, node_named(tree, "Shared")[:files],
      "Brief.md stands where Shared's insides do")
  end

  # What the viewer may do to a file is its folder's `files`, so one drawing of
  # a file's row is every viewer's (LibraryTreeBroadcaster).
  test "a file's node says nothing about who is looking" do
    custom_tree_fixture
    grant!(@person, @shared)

    [tree_for(@person), tree_for(@owner), tree].each do |tree|
      brief = node_named(tree, "Brief.md")
      assert_empty brief.slice(:read_only, :locked, :deletes)
    end
    assert_equal node_named(tree, "Brief.md").except(:object),
      LibraryFolderTreeBuilder.new(library: @library).file_node_for(ContentItem.find_by!(name: "Brief.md")).except(:object)
  end

  test "an editor grant opens its folder and everything below it to writes, and not to delete" do
    custom_tree_fixture
    grant!(@person, @open)
    grant!(@person, @shared, role: "editor")

    tree = tree_for(@person)

    assert tree[:read_only], "the library root is nobody's grant"
    ["Shared", "Drafts"].each do |name|
      node = node_named(tree, name)
      assert_not node[:read_only], name
      assert_not node[:locked], name
      assert_not node[:deletes], name
    end
    assert_equal({read_only: false, locked: false, deletes: false}, node_named(tree, "Shared")[:files])
    assert node_named(tree, "Shared")[:accepts_children]
    assert node_named(tree, "Drafts")[:accepts_children]
    assert node_named(tree, "open")[:read_only], "a folder granted to read stays closed"
  end

  # Inside, not the folder itself: deleting or moving a folder is asked of the
  # folder holding it (ContentAccess::ON_ITSELF).
  test "a member grant reaches delete inside its folder, and not the folder's own row" do
    custom_tree_fixture
    inside = create_folder!(library: @library, parent: @owned, name: "Inside")
    grant!(@person, @shared, role: "editor")
    grant!(@person, @owned, role: "member")

    tree = tree_for(@person)

    owned = node_named(tree, "Owned")
    assert_not owned[:read_only]
    assert_not owned[:deletes]
    assert_equal false, owned[:moves]
    assert node_named(tree, inside.name)[:deletes]
    assert node_named(tree, inside.name)[:moves]
    assert_not node_named(tree, "Shared")[:deletes]
  end

  # Whole, so nothing is a passage; locked from the top until the granted folder.
  test "a viewer with an editor grant sees the whole library, locked except below the granted folder" do
    custom_tree_fixture
    grant!(@person, @shared, role: "editor", library_role: "viewer")

    tree = tree_for(@person)

    assert tree[:read_only]
    assert_includes all_names(tree), "github-search"
    assert_includes all_names(tree), "Private.md"
    tasks = node_named(tree, "tasks")
    assert_nil tasks[:passage]
    assert tasks[:read_only]
    assert tasks[:locked]
    assert_not node_named(tree, "Shared")[:read_only]
    assert_not node_named(tree, "Drafts")[:locked]
    assert_not node_named(tree, "Shared")[:files][:read_only], "Brief.md is writable"
    assert node_named(tree, "tasks")[:files][:read_only], "Private.md is not"
  end

  test "an editor writes everywhere and deletes only where a grant reaches it" do
    custom_tree_fixture
    grant!(@person, @owned, role: "member", library_role: "editor")

    tree = tree_for(@person)

    assert_not tree[:read_only]
    assert tree[:accepts_children]
    assert_not node_named(tree, "Shared")[:read_only]
    assert_not node_named(tree, "Shared")[:deletes]
    # The grant reaches inside Owned; Owned itself is the library role's, which
    # edits and does not delete.
    assert_not node_named(tree, "Owned")[:deletes]
    assert node_named(tree, "Owned")[:moves]
  end

  test "a member's tree, and one drawn for nobody in particular, is the whole library, writable and deletable" do
    custom_tree_fixture

    [tree_for(@owner), tree].each do |tree|
      assert_not tree[:read_only]
      assert tree[:accepts_children]
      shared = node_named(tree, "Shared")
      assert_not shared[:read_only]
      assert_not shared[:locked]
      assert shared[:deletes]
      assert_nil shared[:passage]
      assert_equal "Shared", shared[:display_name]
    end
  end

  test "a custom member with no grant gets an empty, locked tree" do
    person = create_user!("person")
    add_member!(@library, person, role: "custom")

    tree = tree_for(person)

    assert_empty tree[:children]
    assert tree[:read_only]
  end

  private

  def find_node(node, &predicate)
    return node if predicate.call(node)

    (node[:children] || []).each do |child|
      found = find_node(child, &predicate)
      return found if found
    end
    nil
  end

  # Flatten every node name in the tree for containment assertions.
  def all_names(node)
    [node[:name]] + Array(node[:children]).flat_map { |child| all_names(child) }
  end
end
