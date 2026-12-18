require "test_helper"

# The catalog view. A skill is a Folder that can sit at any depth under any
# parent, so the question this answers — what can this library already do — is
# not reachable by scoping to a folder, which would mean already knowing where
# every skill lives.
class Skills::ListToolTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("cataloger")
    @library = create_library!(name: "Skill shelf", owner: @user)
    @data_analysis = create_skill!(library: @library, name: "data-analysis",
      description: "Analyze CSV and JSON data with pandas")
    @github_search = create_skill!(library: @library, name: "github-search",
      description: "Search code and issues on GitHub")
    @context = tool_context(@user, scopes: ["content:read"])
  end

  def listed(**args)
    response_text(Skills::ListTool.call(server_context: @context, library: @library.slug, **args))
  end

  test "lists a skill with its description, path and folder id" do
    skill = @data_analysis.skill_index
    output = listed

    assert_includes output, "#{skill.path}  (skill folder #{skill.folder_id},"
    assert_includes output, skill.description
  end

  test "the description is there, because a name does not say what a skill is for" do
    assert_includes listed, "Analyze CSV and JSON data"
  end

  # The whole point: a skill nested several folders deep is as findable as one
  # at the root. This is the case folder scoping cannot reach.
  test "finds a skill wherever it sits" do
    parent = create_folder!(library: @library, name: "team-tools")
    nested = create_folder!(library: @library, parent: parent, name: "deep-shelf")
    buried = create_skill!(library: @library, parent: nested, name: "buried-skill", description: "Three folders down")

    assert_includes listed, "(skill folder #{buried.id},"
  end

  # The id printed has to be the one that acts on the skill, or naming it is
  # worse than printing nothing.
  test "the printed id is the folder id that moves the skill" do
    skill = @data_analysis.skill_index

    assert_equal skill.folder, @context.find_folder!(skill.folder_id)
  end

  test "another library's skills are absent" do
    other = create_library!(name: "Other shelf", owner: create_user!("other-owner"))
    elsewhere = create_skill!(library: other, name: "other-library-skill")
    add_member!(other, @user)

    refute_includes listed, "other-library-skill"
    refute_includes listed, elsewhere.id
  end

  test "query narrows by name, description or path" do
    assert_includes listed(query: "pandas"), "data-analysis"
    refute_includes listed(query: "pandas"), "github-search"
    assert_includes listed(query: "github"), "github-search"
  end

  # A user typing a wildcard should search for it, not match everything.
  test "LIKE wildcards in a query are searched for, not interpreted" do
    assert_match(/No skills match/, listed(query: "%"))
    assert_match(/No skills match/, listed(query: "_"))
  end

  test "an empty catalog says so rather than returning nothing" do
    SkillIndex.where(library_id: @library.id).delete_all

    assert_match(/no skills/i, listed)
  end

  test "limit is clamped and truncation is announced" do
    assert_match(/more than 1 skill/, listed(limit: 1))
    refute_match(/more than/, listed)
  end

  # Besides the catalog itself: the library the slug names, and the caller's
  # role in it, which decides whether the catalog is the library's or only the
  # folders their grants name (ReachableLibraries#index_rows).
  test "the catalog costs one query" do
    assert_operator queries_in { listed }, :<=, 3, "expected the library lookup, the role lookup and one catalog query"
  end

  # ─ Custom members ───────────────────────────────────────────────────────
  # The catalog is what factorin_list's tree shows, and for a custom member
  # that is the folders their grants name: a skill is listed when a grant
  # covers its folder, and not otherwise.

  def custom_listed(folder = nil)
    person = create_user!("custom-member")
    folder ? grant!(person, folder) : add_member!(@library, person, role: "custom")
    context = tool_context(person, scopes: ["content:read"])
    response_text(Skills::ListTool.call(server_context: context, library: @library.slug))
  end

  test "a custom member's catalog holds the skill a grant names and no other" do
    output = custom_listed(@github_search)

    assert_includes output, "(skill folder #{@github_search.id},"
    refute_includes output, @data_analysis.id
    refute_includes output, "Analyze CSV and JSON data"
  end

  test "a custom member's catalog holds a skill under a granted folder" do
    parent = create_folder!(library: @library, name: "team-tools")
    buried = create_skill!(library: @library, parent: parent, name: "buried-skill", description: "One folder down")

    output = custom_listed(parent)

    assert_includes output, "(skill folder #{buried.id},"
    refute_includes output, @data_analysis.id
  end

  test "a custom member whose grants cover no skill is told the catalog is empty" do
    assert_match(/no skills/i, custom_listed(create_folder!(library: @library, name: "Tasks")))
  end

  test "a custom member with no grant at all is told the catalog is empty" do
    assert_match(/no skills/i, custom_listed)
  end

  # ─ Manifest size ──────────────────────────────────────────────────────────
  #
  # A SKILL.md is loaded in full every time its skill is used, so a bloated one
  # is a cost paid on every run — while reference files beside it are read only
  # when needed. Without a number per row, finding the bloated ones would mean
  # reading every manifest in the library, one call each.

  test "each skill reports the size of its manifest" do
    @data_analysis.skill_index.update!(skill_md_byte_size: 4_096)

    assert_includes listed, "SKILL.md 4096 bytes"
  end

  test "min_skill_md_bytes finds the bloated manifests and nothing else" do
    bloated = @data_analysis.skill_index
    bloated.update!(skill_md_byte_size: 20_000)
    @github_search.skill_index.update!(skill_md_byte_size: 800)

    output = listed(min_skill_md_bytes: 10_000)

    assert_includes output, bloated.path
    refute_includes output, "github-search"
  end

  test "the worst offender comes first, because that is the question" do
    @data_analysis.skill_index.update!(skill_md_byte_size: 12_000)
    @github_search.skill_index.update!(skill_md_byte_size: 30_000)

    output = listed(min_skill_md_bytes: 1)

    assert_operator output.index("github-search"), :<, output.index("data-analysis")
  end

  # The whole point of the filter: one call, not one call per skill.
  test "finding bloated manifests costs one query" do
    @data_analysis.skill_index.update!(skill_md_byte_size: 20_000)

    assert_operator queries_in { listed(min_skill_md_bytes: 10_000) }, :<=, 3
  end

  # Indexing is what keeps the number honest, so it has to be written by the
  # same path that writes the label and description.
  test "the size is recomputed when a skill is reindexed" do
    @data_analysis.skill_index.update!(skill_md_byte_size: 0)

    SkillIndexer.apply!(@data_analysis)

    assert_equal Skill.new(@data_analysis).skill_md_content.bytesize,
      @data_analysis.reload.skill_index.skill_md_byte_size
  end

  private

  # The statements the block runs, the cached and the schema's aside.
  def queries_in(&block)
    queries = 0
    counter = ->(_name, _start, _finish, _id, payload) do
      queries += 1 unless payload[:cached] || payload[:name] == "SCHEMA"
    end
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &block)
    queries
  end
end
