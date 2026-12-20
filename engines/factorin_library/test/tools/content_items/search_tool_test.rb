require "test_helper"

# factorin_search is the one tool whose scope is the whole shelf rather than one
# library: somebody looking for what they know about pricing wants every
# library included, and `library` narrows it back to one.
class ContentItems::SearchToolTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("searcher")
    @personal = create_library!(name: "Searcher's own", owner: @user)
    @team = create_library!(name: "Searching team", owner: create_user!("team-owner"))
    add_member!(@team, @user)
    @context = tool_context(@user, scopes: ["content:read"])
  end

  def search(**args) = response_text(ContentItems::SearchTool.call(server_context: @context, **args))

  def note!(library, name, body, folder: nil)
    create_note!(library: library, folder: folder, name: name, body: body, user: @user, source: "mcp").content_item
  end

  test "spans every reachable library and labels which one each hit came from" do
    note!(@personal, "Mine.md", "the pricing model is per seat")
    note!(@team, "Theirs.md", "the pricing model is per seat")

    output = search(query: "pricing model")

    assert_includes output, "#{@personal.slug}:"
    assert_includes output, "#{@team.slug}:"
  end

  test "`library` narrows it to one, and a single library is left unlabeled" do
    note!(@personal, "Mine.md", "the pricing model is per seat")
    note!(@team, "Theirs.md", "the pricing model is per seat")

    output = search(query: "pricing model", library: @team.slug)

    assert_includes output, "Theirs.md"
    refute_includes output, "Mine.md"
    refute_includes output, "#{@team.slug}:", "one library searched: the answer reads as it always did"
  end

  # Asked about a library they don't belong to, a model given a bare "No
  # content matches" may tell the person the library is not connected yet.
  # Naming what was searched is the fact it needs.
  test "an empty search names the libraries it covered, and only those" do
    elsewhere = create_library!(name: "Someone else's", owner: create_user!("stranger"))

    output = search(query: "Roadmap")

    assert_match(/\ANo content matches "Roadmap" in the libraries this connection reaches: /, output)
    assert_includes output, "#{@personal.name} (library: #{@personal.slug}"
    assert_includes output, "#{@team.name} (library: #{@team.slug}"
    refute_includes output, elsewhere.slug, "a library this person does not belong to is never named"
  end

  test "an empty search of one library names that library" do
    output = search(query: "Roadmap", library: @team.slug)

    assert_equal %(No content matches "Roadmap" in #{@team.name} (library: #{@team.slug}).), output
  end

  # Appending each library's results and taking the first `limit` would let
  # whichever library came first fill the whole answer — "search everything"
  # that silently searched one. Each library is heard once before any is heard
  # twice. Ranking across libraries is not comparable anyway: each score is
  # relative to its own corpus.
  test "a crowded library cannot squeeze the others out of a capped answer" do
    3.times { |i| note!(@personal, "Personal #{i}.md", "widget pricing notes") }
    note!(@team, "Team.md", "widget pricing notes")

    output = search(query: "widget pricing", limit: 2)

    assert_includes output, "#{@team.slug}:", "the second library still gets a line"
    assert_equal 2, output.lines.count { it.include?("(note ") }
  end

  test "a folder narrows to its own library without naming one" do
    note!(@team, "Theirs.md", "the pricing model is per seat")
    folder = create_folder!(library: @personal, name: "Tasks")
    note!(@personal, "Mine.md", "the pricing model is per seat")

    output = search(query: "pricing model", folder_id: folder.id)

    refute_includes output, "Theirs.md"
  end

  # The straddle check ToolContext#library! applies to every tool: an id and a
  # library that disagree is a refusal, not a silent preference for one of them.
  test "a folder and a library that disagree is refused" do
    folder = create_folder!(library: @personal, name: "Tasks")

    output = search(query: "anything", folder_id: folder.id, library: @team.slug)

    assert_match(/does not hold/, output)
  end

  # A note's id sent as folder_id must not come back as Active Record's own
  # message, which carries the scoped query: the reachability subqueries, the
  # grant join and the archive filter. The model needs to know only that no
  # folder it reaches has that id.
  test "a folder_id that names no reachable folder is refused without the query" do
    note = note!(@personal, "Mine.md", "the pricing model is per seat")

    response = ContentItems::SearchTool.call(server_context: @context, query: "pricing", folder_id: note.id)
    output = response_text(response)

    assert response.error?
    assert_equal "Error: no folder #{note.id} in a library this connection reaches", output
    refute_match(/WHERE|SELECT|library_memberships/, output)
  end

  test "a custom member's search reaches only what their grant covers" do
    granted = create_folder!(library: @personal, name: "Granted")
    note!(@personal, "Inside.md", "the pricing model is per seat", folder: granted)
    note!(@personal, "Outside.md", "the pricing model is per seat")
    person = create_user!("custom-member")
    grant!(person, granted)
    context = tool_context(person, scopes: ["content:read"])

    output = response_text(ContentItems::SearchTool.call(server_context: context, query: "pricing model", library: @personal.slug))

    assert_includes output, "Inside.md"
    refute_includes output, "Outside.md"
  end

  test "ranks the best match first" do
    note!(@personal, "Standup.md", "notes, and the pricing model came up once")
    note!(@personal, "Pricing model.md", "The pricing model is per seat. A pricing model review is due.")

    output = search(query: "pricing model", library: @personal.slug)

    assert_operator output.index("Pricing model.md"), :<, output.index("Standup.md")
  end

  test "a frontmatter filter keeps only the files that carry it, with or without a query" do
    note!(@personal, "Draft.md", "---\nstatus: draft\n---\nthe pricing model")
    note!(@personal, "Final.md", "---\nstatus: final\n---\nthe pricing model")

    filtered = search(query: "pricing", frontmatter: {status: "draft"}, library: @personal.slug)
    alone = search(frontmatter: {status: "draft"}, library: @personal.slug)

    [filtered, alone].each do |output|
      assert_includes output, "Draft.md"
      refute_includes output, "Final.md"
    end
  end

  test "a search with neither a query nor a filter is refused" do
    response = ContentItems::SearchTool.call(server_context: @context)

    assert response.error?
    assert_includes response_text(response), "send a query, frontmatter, or both"
  end

  test "exact finds the literal string" do
    note!(@personal, "Literal.md", "a 100% match")
    note!(@personal, "Decoy.md", "a 100 percent match")

    output = search(query: "100%", exact: true, library: @personal.slug)

    assert_includes output, "Literal.md"
    refute_includes output, "Decoy.md"
  end

  # A skill is found as one, as factorin_read reads it: by the skill's id,
  # with each line labeled by its file.
  test "a match in a skill's files returns the skill once, with each line's file" do
    skill = create_skill!(library: @personal, name: "tomato-care", body: "Water the tomatoes daily.")
    note!(@personal, "pests.md", "Tomatoes draw aphids.", folder: skill)
    note!(@personal, "Garden.md", "Plant tomatoes in May.")

    response = ContentItems::SearchTool.call(server_context: @context, query: "tomatoes", library: @personal.slug)
    found = response.structured_content[:results].find { it[:kind] == "skill" }

    assert_equal skill.id, found[:id]
    assert_equal "tomato-care", found[:path]
    assert_equal %w[SKILL.md pests.md], found[:matches].map { it[:file] }.uniq.sort
    assert_equal 1, response.structured_content[:results].count { it[:kind] == "skill" }
    assert_includes response_text(response), "tomato-care  (skill #{skill.id})"
    assert_includes response_text(response), "pests.md 1: Tomatoes draw aphids."

    notes = response_text(ContentItems::SearchTool.call(server_context: @context, query: "tomatoes", kinds: ["note"], library: @personal.slug))
    assert_includes notes, "Garden.md"
    refute_includes notes, "tomato-care"
  end
end
