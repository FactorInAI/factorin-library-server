# frozen_string_literal: true

require "test_helper"

# factorin_history: a file's versions, newest first, a page at a time, to
# whoever reads the file.
class ContentVersions::HistoryToolTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @owner = create_user!("history-owner")
    @library = create_library!(name: "Histories", owner: @owner)
    @item = create_note!(library: @library, name: "Plan.md", body: "one\n", user: @owner, source: "editor").item
    @context = tool_context(@owner)
  end

  def history(context: @context, **arguments) = ContentVersions::HistoryTool.call(id: @item.id, server_context: context, **arguments)

  def said(response) = response_text(response)

  test "lists each version with its number, time, person, surface and message, newest first" do
    ContentVersionImporter.call(content_item: @item, payload: {"body" => "two"}, user: @owner, source: "mcp", message: "Second pass")

    answer = history.structured_content

    assert_equal [@item.id, "Plan.md", 2], [answer[:id], answer[:path], answer[:current_version]]
    newest, oldest = answer[:versions]
    assert_equal [2, 1], [newest[:version], oldest[:version]]
    assert_equal [PersonNameHelper.of(@owner), "MCP", "Second pass"], [newest[:by], newest[:through], newest[:message]]
    assert_equal [PersonNameHelper.of(@owner), "Editor"], [oldest[:by], oldest[:through]]
    assert_equal @item.current_version.created_at.iso8601, newest[:at]
    refute oldest.key?(:message)
    refute answer.key?(:next_before)
  end

  test "says how many lines a version changed, once its diff is computed" do
    perform_enqueued_jobs do
      ContentVersionImporter.call(content_item: @item, payload: {"body" => "one\ntwo\nthree\n"}, user: @owner, source: "mcp")
    end

    newest = history.structured_content[:versions].first

    assert_equal [2, 0], [newest[:lines_added], newest[:lines_removed]]
  end

  test "a binary file says its size and type, and counts no lines" do
    image = perform_enqueued_jobs { create_attachment!(library: @library, user: @owner) }
    entry = ContentVersions::HistoryTool.call(id: image.id, server_context: @context).structured_content[:versions].first

    assert_equal [sample_png.bytesize, "image/png"], [entry[:bytes], entry[:content_type]]
    refute entry.key?(:lines_added)
    refute entry.key?(:lines_removed)
  end

  test "a text attachment counts its lines as well" do
    text = perform_enqueued_jobs do
      create_attachment!(library: @library, user: @owner, name: "notes.txt", bytes: "one\ntwo\n", content_type: "text/plain")
    end
    entry = ContentVersions::HistoryTool.call(id: text.id, server_context: @context).structured_content[:versions].first

    assert_equal [8, "text/plain", 2, 0], entry.values_at(:bytes, :content_type, :lines_added, :lines_removed)
  end

  # Its text may itself read like the type-and-size diff a binary file gets.
  test "a text attachment whose lines look like metadata still counts them" do
    yaml = perform_enqueued_jobs do
      create_attachment!(library: @library, user: @owner, name: "c.yml", bytes: "content: before\n", content_type: "text/plain")
    end
    entry = ContentVersions::HistoryTool.call(id: yaml.id, server_context: @context).structured_content[:versions].first

    assert_equal [1, 0], entry.values_at(:lines_added, :lines_removed)
  end

  # A changed line's own text may start with the marks a diff's file header
  # uses: a thematic break removed, a line of plus signs added.
  test "counts a changed line that itself starts with dashes or plus signs" do
    perform_enqueued_jobs do
      ContentVersionImporter.call(content_item: @item, payload: {"body" => "one\n\n---\n\ntwo\n"}, user: @owner, source: "mcp")
      ContentVersionImporter.call(content_item: @item, payload: {"body" => "one\n\n+++\n\ntwo\n"}, user: @owner, source: "mcp")
    end

    newest = history.structured_content[:versions].first

    assert_equal [1, 1], [newest[:lines_added], newest[:lines_removed]]
  end

  test "a rollback names the version it restored" do
    ContentVersionImporter.call(content_item: @item, payload: {"body" => "two"}, user: @owner, source: "mcp")
    ContentItemRestorer.call(content_item: @item, target_version_number: 1, user: @owner)

    newest = history.structured_content[:versions].first

    assert_equal [3, "Rollback", 1], [newest[:version], newest[:through], newest[:rolled_back_to]]
  end

  test "pages by a cursor on the version number" do
    4.times { |n| NoteManager.update!(item_id: @item.id, user: @owner, body: "body #{n}", source: "editor") }

    first = history(limit: 2).structured_content
    second = history(limit: 2, before: first[:next_before]).structured_content
    last = history(limit: 2, before: second[:next_before]).structured_content

    assert_equal [[5, 4], [3, 2], [1]], [first, second, last].map { |page| page[:versions].map { it[:version] } }
    assert_equal [4, 2], [first[:next_before], second[:next_before]]
    refute last.key?(:next_before)
  end

  test "a viewer reads the history, since history goes with reading" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")

    answer = history(context: tool_context(viewer, scopes: %w[content:read]))

    refute answer.error?, said(answer)
    assert_equal [1], answer.structured_content[:versions].map { it[:version] }
  end

  test "a custom member reads history inside a grant and not outside one" do
    custom = create_user!("custom")
    granted = create_folder!(library: @library, name: "Granted")
    inside = create_note!(library: @library, folder: granted, name: "Inside.md", user: @owner).item
    grant!(custom, granted, role: "viewer")
    context = tool_context(custom, scopes: %w[content:read])

    seen = ContentVersions::HistoryTool.call(id: inside.id, server_context: context)
    hidden = history(context: context)

    refute seen.error?, said(seen)
    assert hidden.error?
    refute_includes said(hidden), "Plan.md"
  end

  test "another library's file is not found" do
    stranger = create_user!("stranger")
    create_library!(name: "Elsewhere", owner: stranger)

    refused = history(context: tool_context(stranger))

    assert refused.error?
    refute_includes said(refused), "Plan.md"
  end

  test "a token without content:read is refused" do
    assert_raises(FactorinLibrary::Tool::PermissionError) do
      history(context: tool_context(@owner, scopes: %w[content:write]))
    end
  end
end
