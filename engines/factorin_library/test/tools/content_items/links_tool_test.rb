# frozen_string_literal: true

require "test_helper"

# factorin_links: what a file links to and what links to it, cut to what the
# person reaches.
class ContentItems::LinksToolTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("linker")
    @library = create_library!(name: "Linked", owner: @user)
    @context = tool_context(@user, scopes: ["content:read"])
    @notes = create_folder!(library: @library, name: "Notes")
  end

  def note(name, body, folder: nil) = create_note!(library: @library, folder: folder, name: name, body: body, user: @user).content_item

  def links(context = @context, **args)
    response = ContentItems::LinksTool.call(server_context: context, **args)
    [response.structured_content, response_text(response)]
  end

  test "a note's links out, broken ones marked, and its links in" do
    plan = note("Plan.md", "See [[Research]] and [[Nowhere]]", folder: @notes)
    research = note("Research.md", "facts", folder: @notes)
    index = note("Index.md", "[the plan](Notes/Plan.md)")

    data, text = links(id: plan.id)

    assert_equal [["Nowhere", true, nil], ["Research", false, research.id]],
      data[:links_out].map { [it[:reference], it[:broken], it[:id]] }
    assert_equal [index.id], data[:links_in].map { it[:id] }
    assert_includes text, "broken: \"Nowhere\""
    assert_includes text, "<- Index.md"
  end

  test "depth 2 goes a step further each way" do
    plan = note("Plan.md", "[[Research]]", folder: @notes)
    research = note("Research.md", "[[Sources]]", folder: @notes)
    sources = note("Sources.md", "x", folder: @notes)
    index = note("Index.md", "[the plan](Notes/Plan.md)")
    home = note("Home.md", "[[Index]]")

    data, = links(id: plan.id, depth: 2)

    out = data[:links_out].first
    assert_equal research.id, out[:id]
    assert_equal [sources.id], out[:links_out].map { it[:id] }
    into = data[:links_in].first
    assert_equal index.id, into[:id]
    assert_equal [home.id], into[:links_in].map { it[:id] }
  end

  test "a skill has links in" do
    skill = create_skill!(library: @library, name: "tidy-mail", user: @user)
    index = note("Index.md", "Follow [[tidy-mail/SKILL.md]]")

    data, = links(id: skill.id)

    assert_equal "skill", data[:kind]
    assert_empty data[:links_out]
    assert_equal [index.id], data[:links_in].map { it[:id] }
  end

  test "a custom member never sees a file outside their grants, either way" do
    plan = note("Plan.md", "[secret](Secret.md)", folder: @notes)
    note("Secret.md", "outside the grant")
    note("Index.md", "[the plan](Notes/Plan.md)")
    person = create_user!("custom")
    grant!(person, @notes)
    context = tool_context(person, scopes: ["content:read"])

    data, text = links(context, id: plan.id)

    assert_empty data[:links_in], "the root note linking here is outside the grant"
    assert_equal [true], data[:links_out].map { it[:broken] }
    assert_nil data[:links_out].first[:id]
    refute_includes text, "Index.md"
  end

  test "an id the person does not reach is refused" do
    other = create_library!(name: "Elsewhere", owner: create_user!("stranger"))
    stranger = create_note!(library: other, name: "Theirs.md", body: "x").content_item

    response = ContentItems::LinksTool.call(server_context: @context, id: stranger.id)

    assert response.error?
  end

  test "depth is 1 or 2" do
    plan = note("Plan.md", "x", folder: @notes)

    response = ContentItems::LinksTool.call(server_context: @context, id: plan.id, depth: 3)

    assert response.error?
  end

  test "a long list says how many there are, and offset reads the rest" do
    plan = note("Plan.md", "x", folder: @notes)
    51.times { |i| note("Linking #{i.to_s.rjust(2, "0")}.md", "[[Plan]]") }

    data, text = links(id: plan.id)

    assert_equal 50, data[:links_in].size
    assert_equal 51, data[:links_in_total]
    assert_equal "Linking 00.md", data[:links_in].first[:path]
    assert_includes text, "1 more: pass offset: 50"

    rest, = links(id: plan.id, offset: 50)
    assert_equal ["Linking 50.md"], rest[:links_in].map { it[:path] }
  end

  test "each step out is one batch, however many files it reaches" do
    counts = [2, 4].map do |width|
      hub = note("Hub #{width}.md", (1..width).map { "[[Mid #{width} #{it}]]" }.join(" "))
      (1..width).each do |i|
        note("Mid #{width} #{i}.md", (1..width).map { "[[Leaf #{width} #{i} #{it}]]" }.join(" "))
        (1..width).each { |j| note("Leaf #{width} #{i} #{j}.md", "x") }
      end
      context = tool_context(@user, scopes: ["content:read"])
      queries { links(context, id: hub.id, depth: 2) }
    end

    assert_equal counts.first, counts.last
  end

  def queries
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:cached] || %w[SCHEMA TRANSACTION].include?(payload[:name]) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { yield }
    count
  end
end
