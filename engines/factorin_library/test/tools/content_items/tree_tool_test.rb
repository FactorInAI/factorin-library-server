# frozen_string_literal: true

require "test_helper"

# The tree is the only discovery surface for folders, so what it prints
# decides what is reachable.
class ContentItems::TreeToolTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Listing", owner: @owner)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, name: "open", parent: @tasks)
    @task = create_note!(library: @library, folder: @open, name: "Task One.md").content_item
    @note = create_note!(library: @library, name: "Note One.md").content_item
    @prompt = create_prompt!(library: @library, name: "Prompt One.md").content_item
    @skill = create_skill!(library: @library, name: "data-analysis")
    @scripts = create_folder!(library: @library, name: "scripts", parent: @skill)
    create_attachment!(library: @library, folder: @scripts, name: "analyze.py", bytes: "print(1)\n",
      content_type: "text/x-python")
    @context = tool_context(@owner, scopes: ["content:read"])
  end

  def rendered
    response_text(ContentItems::TreeTool.call(server_context: @context, library: @library.slug))
  end

  # factorin_move needs a destination UUID, and this is the only
  # place one can be found: factorin_create with kind folder is no way round it, because naming an
  # existing folder is correctly refused as a duplicate.
  test "every ordinary folder prints its id" do
    assert_match(/#{Regexp.escape(@tasks.name)}\/\s+\(folder #{@tasks.id}\)/, rendered)
  end

  # A skill IS a Folder. Printing its id labeled only "skill" would read as a
  # record of its own, making the obvious next step move_file — which answers
  # "couldn't find", because a skill is not a content item.
  test "a skill says it is a folder, and prints the id that moves it" do
    line = rendered.lines.find { it.include?(@skill.name) }

    refute_nil line
    assert_includes line, "skill folder #{@skill.id}"
  end

  # The id a skill prints has to be the one factorin_move accepts, or naming it
  # is worse than printing nothing.
  test "the printed skill id is the folder id that moves it" do
    assert_equal @skill, @context.find_folder!(@skill.id)
  end

  test "files still print their own ids and kinds" do
    assert_match(/#{Regexp.escape(@task.name)}\s+\(\w+ #{@task.id}\)/, rendered)
  end

  # ─ Kind filtering ─────────────────────────────────────────────────────────

  def rendered_with(kinds)
    response_text(ContentItems::TreeTool.call(server_context: @context, library: @library.slug, kinds: kinds))
  end

  # What would otherwise slip past: pruning must only happen when
  # something was filtered out. Unfiltered, an empty folder is a real place
  # somebody made and it stays.
  test "an unfiltered listing is unchanged, empty folders and all" do
    empty = create_folder!(library: @library, name: "nothing-in-here")

    assert_includes rendered, "nothing-in-here/  (folder #{empty.id})"
  end

  test "a folder holding nothing of the requested kind disappears" do
    empty = create_folder!(library: @library, name: "nothing-in-here")

    refute_includes rendered_with(["prompt"]), "nothing-in-here"
    refute_includes rendered_with(["prompt"]), empty.id
  end

  test "filtering to a kind drops the others" do
    output = rendered_with(["prompt"])

    refute_includes output, @task.id
    assert_includes output, @prompt.id
    assert_includes rendered_with(["note"]), @task.id
  end

  # Skills are selectable because "where are my skills" is a question about the
  # tree, distinct from what factorin_list_skills answers.
  test "asking for skills shows the skill folders in place" do
    output = rendered_with(["skill"])

    assert_includes output, "skill folder #{@skill.id}"
    refute_includes output, @task.id
  end

  test "a skill holding a match survives a filter that does not name skill" do
    create_note!(library: @library, folder: @skill, name: "helper.md")

    assert_includes rendered_with(["note"]), "skill folder #{@skill.id}"
  end

  test "an unknown kind is refused as recoverable text" do
    text = response_text(ContentItems::TreeTool.call(server_context: @context, library: @library.slug, kinds: ["bogus"]))

    assert_match(/Error:.*bogus/, text)
  end

  test "an empty kinds array means everything, not nothing" do
    assert_equal rendered, rendered_with([])
  end

  # A subfolder inside a skill must not print the ENCLOSING skill's id labeled
  # as its own — a real id, the wrong record, so moving "that folder" would
  # move the whole skill. Its own id is withheld on purpose: nothing refuses
  # to reparent a folder out of its skill, so offering one would be offering a
  # way to break it.
  test "a skill subfolder prints no id, least of all the skill's" do
    line = rendered.lines.find { it.include?("#{@scripts.name}/") }

    refute_nil line, "expected the skill subfolder to appear"
    refute_includes line, @skill.id
    refute_includes line, @scripts.id
  end

  # The tree's flat half spells out each line's path, so a model need not
  # count indentation to know where a file is.
  test "each entry carries its kind, id and full path" do
    entries = ContentItems::TreeTool.call(server_context: @context, library: @library.slug).structured_content[:entries]

    assert_includes entries, {kind: "folder", id: @open.id, path: @open.path}
    assert_includes entries, {kind: @task.kind, id: @task.id, path: @task.path}
    assert_includes entries, {kind: "skill", id: @skill.id, path: @skill.path}
  end

  test "a token without content:read is refused" do
    context = tool_context(@owner, scopes: ["content:write"])

    assert_raises(FactorinLibrary::Tool::PermissionError) do
      ContentItems::TreeTool.call(server_context: context, library: @library.slug)
    end
  end

  # ─ Attachment filters ─────────────────────────────────────────────────────
  #
  # "What images are in here" is unanswerable by name: you would have to know
  # the names already, which is the thing you are trying to find out.
  # content_type and byte_size are on AttachmentIndex, so the tree filters on
  # them.

  def filtered(**args)
    response_text(ContentItems::TreeTool.call(server_context: @context, library: @library.slug, **args))
  end

  test "content_type finds every image without knowing a single name" do
    png = create_attachment!(library: @library, name: "chart.png", content_type: "image/png")
    pdf = create_attachment!(library: @library, name: "report.pdf", content_type: "application/pdf")

    output = filtered(content_type: "image/")

    assert_includes output, png.id
    refute_includes output, pdf.id
  end

  test "an exact content type matches too" do
    pdf = create_attachment!(library: @library, name: "report.pdf", content_type: "application/pdf")

    assert_includes filtered(content_type: "application/pdf"), pdf.id
  end

  test "asking about content type implies attachments, since nothing else has one" do
    create_attachment!(library: @library, name: "chart.png", content_type: "image/png")

    refute_includes filtered(content_type: "image/"), @task.id
  end

  test "size bounds narrow to the attachments inside them" do
    small = create_attachment!(library: @library, name: "small.png", bytes: "x" * 10)
    large = create_attachment!(library: @library, name: "large.png", bytes: "x" * 5_000)

    assert_includes filtered(min_bytes: 1_000), large.id
    refute_includes filtered(min_bytes: 1_000), small.id

    assert_includes filtered(max_bytes: 1_000), small.id
    refute_includes filtered(max_bytes: 1_000), large.id
  end

  test "bounds compose into a range" do
    create_attachment!(library: @library, name: "tiny.png", bytes: "x" * 10)
    middle = create_attachment!(library: @library, name: "middle.png", bytes: "x" * 500)
    create_attachment!(library: @library, name: "huge.png", bytes: "x" * 9_000)

    output = filtered(min_bytes: 100, max_bytes: 1_000)

    assert_includes output, middle.id
    assert_equal 1, output.scan("attachment ").length
  end

  test "a LIKE wildcard in a content type is matched literally" do
    create_attachment!(library: @library, name: "chart.png", content_type: "image/png")

    refute_includes filtered(content_type: "%"), "chart.png"
  end

  # ─ Custom members ───────────────────────────────────────────────────────
  # A custom member reaches the folders their grants name, so the tree they
  # are shown is those subtrees and nothing beside them (VisibleLibrary). The
  # folders above a granted one are passages: drawn by name, with nothing of
  # their own in them, so every file sits at the one path it has on every
  # surface.

  def custom_context(folder, role: "viewer")
    person = create_user!("custom")
    grant!(person, folder, role: role)
    tool_context(person, scopes: ["content:read"])
  end

  def listed(context, **args)
    ContentItems::TreeTool.call(server_context: context, library: @library.slug, **args)
  end

  test "a custom member's tree holds only the granted subtree" do
    output = response_text(listed(custom_context(@tasks)))

    assert_includes output, @task.id
    assert_includes output, @open.name
    refute_includes output, @prompt.id
    refute_includes output, @note.id
    refute_includes output, @skill.id
  end

  # One path per file: a grant on tasks/open lists its note at
  # tasks/open/<name>, the path a whole member's tree gives it, with tasks/
  # there only as the way through.
  test "a custom member's file has the path a whole member's tree gives it" do
    beside = create_note!(library: @library, folder: @tasks, name: "Beside.md", body: "x", source: "mcp").content_item
    context = custom_context(@open)

    theirs = listed(context).structured_content[:entries]
    whole = listed(@context).structured_content[:entries]

    assert_equal @task.path, theirs.find { it[:id] == @task.id }[:path]
    assert_equal whole.find { it[:id] == @task.id }[:path], theirs.find { it[:id] == @task.id }[:path]
    assert_equal [@tasks.path, @open.path, @task.path], theirs.map { it[:path] },
      "the passage, the granted folder and its note, and nothing else"
    refute_includes theirs.map { it[:id] }, beside.id, "a passage lists no file of its own"
  end

  test "a custom member with no grant is shown an empty tree" do
    person = create_user!("custom")
    add_member!(@library, person, role: "custom")

    response = listed(tool_context(person, scopes: ["content:read"]))

    refute response.error?, response_text(response)
    assert_empty response.structured_content[:entries]
  end

  # The role a grant carries decides what is written, never what is listed.
  test "an editor grant lists the same subtree a viewer grant does" do
    context = custom_context(@open, role: "editor")

    paths = listed(context).structured_content[:entries].map { it[:path] }

    assert_includes paths, @task.path
    refute_includes paths, @note.path
  end
end
