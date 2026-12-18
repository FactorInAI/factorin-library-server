# frozen_string_literal: true

require "test_helper"

# factorin_read for a custom member: a member whose library role reaches
# nothing, so what they read is what their grants name and nothing beside it,
# whether it is asked for by id, by path or by a link written in a file.
class ContentItems::ReadToolTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Reading", owner: @owner)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, name: "open", parent: @tasks)
    @origin = create_note!(library: @library, folder: @open, name: "Task One.md", body: "Do the task.").content_item
    @private_item = create_note!(library: @library, name: "Private Note.md", body: "Nobody granted reads this.").content_item
    @skill = create_skill!(library: @library, name: "data-analysis")
    scripts = create_folder!(library: @library, name: "scripts", parent: @skill)
    create_attachment!(library: @library, folder: scripts, name: "analyze.py", bytes: "print('hi')\n",
      content_type: "text/x-python")

    @person = create_user!("custom")
    @grant = grant!(@person, @open)
    @context = context_for(@person)
  end

  test "a custom member reads a granted file by slug or relative link" do
    assert_equal @origin.id, JSON.parse(lookup("/#{@origin.path}"))["id"]
    assert_equal @origin.id, JSON.parse(lookup("./#{@origin.name}", origin_id: @origin.id))["id"]
  end

  test "a custom member cannot resolve an absolute or bare link outside the grant" do
    ["/#{@private_item.path}", @private_item.name, "../../#{@private_item.name}"].each do |link|
      result = lookup(link, origin_id: @origin.id)
      assert_match(/nothing in the library matches/, result)
      refute_includes result, @private_item.id
      refute_includes result, @private_item.to_facade.body
    end
  end

  test "a custom member cannot resolve a skill or its support files outside the grant" do
    %w[/data-analysis /data-analysis/SKILL.md /data-analysis/scripts/analyze.py].each do |link|
      assert_match(/nothing in the library matches/, lookup(link))
    end
  end

  test "a custom member can resolve a granted skill and its manifest" do
    @grant.update!(folder: @skill)
    %w[/data-analysis /data-analysis/SKILL.md].each do |link|
      assert_equal @skill.id, JSON.parse(lookup(link))["id"]
    end
  end

  test "a custom member cannot read a file or folder outside the grant by id" do
    [@private_item.id, @skill.id].each do |id|
      result = read(id: id)
      assert result.error?
      assert_match(/nothing you can reach/, response_text(result))
    end
  end

  test "a custom member reads a granted file and a granted folder by id" do
    item = read(id: @origin.id)
    refute item.error?, response_text(item)
    assert_equal @origin.id, JSON.parse(response_text(item))["id"]

    folder = read(id: @open.id)
    refute folder.error?, response_text(folder)
    assert_equal "folder", JSON.parse(response_text(folder))["kind"]
  end

  # The folder above a granted one is a passage: drawn in the tree by name so
  # the granted folder hangs where its path says, and not itself readable.
  test "a custom member cannot read the folder above a granted one" do
    result = read(id: @tasks.id)

    assert result.error?
    assert_match(/nothing you can reach/, response_text(result))
  end

  # A grant only reads or writes: the role it carries changes nothing about
  # what is outside it.
  test "an editor grant reads no further than a viewer grant" do
    @grant.update!(role: "editor")

    assert_equal @origin.id, JSON.parse(lookup("/#{@origin.path}"))["id"]
    assert_match(/nothing in the library matches/, lookup("/#{@private_item.path}"))
  end

  # The membership outlives the grant: the library is still theirs to name,
  # and there is nothing in it they reach.
  test "a revoked grant leaves the library reachable and the file not" do
    @grant.destroy!

    assert_match(/nothing in the library matches/, lookup("/#{@origin.path}"))
    by_id = read(id: @origin.id)
    assert by_id.error?
    assert_match(/nothing you can reach/, response_text(by_id))
  end

  test "a removed membership no longer resolves the library" do
    @library.library_memberships.find_by!(user: @person).destroy!

    assert_match(/is reachable with your credentials/, lookup("/#{@origin.path}"))
  end

  test "members whose role reaches the whole library still resolve files outside the granted subtree" do
    @context = context_for(@owner)
    assert_equal @private_item.id, JSON.parse(lookup("/#{@private_item.path}"))["id"]
  end

  # With no shelf of references (ToolContext::NoReferences), an id outside
  # every reachable library is simply not found.
  test "a row in a library the person does not reach is not found by id" do
    elsewhere = create_library!(name: "Elsewhere", owner: create_user!("stranger"))
    other = create_note!(library: elsewhere, name: "Theirs.md", body: "Not yours.").content_item

    result = read(id: other.id, context: context_for(@owner))

    assert result.error?
    refute_includes response_text(result), "Not yours."
  end

  test "a token without content:read is refused before anything is read" do
    context = tool_context(@owner, scopes: ["content:write"])

    assert_raises(FactorinLibrary::Tool::PermissionError) { read(id: @origin.id, context: context) }
  end

  # How many files link here, counted in what the reader reaches: a link from
  # a file outside the grant is not theirs to count, and a file linking twice
  # is one file.
  test "a read counts the backlinks the reader reaches" do
    create_note!(library: @library, folder: @open, name: "Linking.md", body: "[[Task One]]")
    create_note!(library: @library, name: "Outside.md", body: "[task](<tasks/open/Task One.md>), [again](tasks/open/Task%20One.md)")

    mine = JSON.parse(response_text(read(id: @origin.id)))
    owners = JSON.parse(response_text(read(id: @origin.id, context: context_for(@owner))))

    assert_equal 1, mine["backlinks"]
    assert_equal 2, owners["backlinks"]
  end

  private

  def context_for(user) = tool_context(user, scopes: ["content:read"])

  def read(context: @context, **arguments) = ContentItems::ReadTool.call(server_context: context, **arguments)

  def lookup(link, **options)
    response_text(ContentItems::ReadTool.call(path: link, library: @library.slug, server_context: @context, **options))
  end
end
