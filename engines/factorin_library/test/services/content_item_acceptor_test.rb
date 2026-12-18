# frozen_string_literal: true

require "test_helper"

# An agent's edit to a note lands immediately, because that is cheap and
# entirely reversible. What keeps it safe is that it stays marked until
# somebody says otherwise — so these are about the mark appearing, clearing,
# and clearing itself when the change is undone. The core's agent is a model
# writing through somebody's own AI app (source "mcp"); a host's other writers
# are its own to test.
class ContentItemAcceptorTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Accepting", owner: @user)
    @note = create_note!(library: @library, name: "Plan.md", body: "mine", user: @user)
    @item = @note.item
  end

  def agent_writes!(body: "written by an agent")
    ContentVersionImporter.call(content_item: @item, payload: {"body" => body}, user: @user, source: "mcp")
  end

  # ── The mark ──────────────────────────────────────────────────────────────

  test "an agent's write is awaiting acceptance" do
    version = agent_writes!

    assert version.authored_by_ai?
    assert version.awaiting_acceptance?
    assert_equal "unaccepted", @item.reload.ai_status
  end

  test "a person's edit is not" do
    version = ContentVersion.coalesce_or_create!(item: @item, payload: {"body" => "mine, again"},
      schema_version: NoteSchemaV1::VERSION, source: "editor", user: @user)

    refute version.authored_by_ai?
    refute version.awaiting_acceptance?
    assert_nil @item.reload.ai_status
  end

  # ── Accepting ─────────────────────────────────────────────────────────────

  test "accepting clears the mark and records who cleared it" do
    agent_writes!

    ContentItemAcceptor.accept!(item_id: @item.id, user: @user)

    version = @item.reload.current_version
    assert version.accepted?
    assert_equal @user.id, version.accepted_by_user_id
    refute version.awaiting_acceptance?
    assert_nil @item.ai_status
  end

  # Each agent write is a version of its own, so an edit pass leaves a stack of
  # them under the file. Accepting is about the file the person looked at, so
  # it clears the whole stack — and stops at the first version that was not
  # waiting, leaving anything beneath it as it was.
  test "accepting clears every unreviewed write beneath the current one" do
    earlier = agent_writes!(body: "earlier")
    edit = ContentVersion.coalesce_or_create!(item: @item, payload: {"body" => "mine, again"},
      schema_version: NoteSchemaV1::VERSION, source: "editor", user: @user)
    stack = %w[one two three].map { agent_writes!(body: it) }

    ContentItemAcceptor.accept!(item_id: @item.id, user: @user)

    stack.each { assert it.reload.accepted?, "v#{it.version_number} should be accepted" }
    refute edit.reload.accepted?
    refute earlier.reload.accepted?, "acceptance stops at the person's own edit"
    assert_nil @item.reload.ai_status
  end

  test "the content itself is untouched by accepting" do
    agent_writes!(body: "the agent's words")

    ContentItemAcceptor.accept!(item_id: @item.id, user: @user)

    assert_equal "the agent's words", Note.load(@item.id).body.strip
  end

  test "accepting something nobody's agent wrote says so" do
    assert_raises(ContentItemAcceptor::NotAwaitingAcceptance) do
      ContentItemAcceptor.accept!(item_id: @item.id, user: @user)
    end
  end

  # Accepting is an edit, asked of the person's role on the file.
  test "a viewer cannot accept" do
    agent_writes!
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")

    assert_raises(SecurityError) { ContentItemAcceptor.accept!(item_id: @item.id, user: viewer) }
    assert_equal "unaccepted", @item.reload.ai_status
  end

  test "accepting announces the item changed" do
    agent_writes!
    events = []
    subscriber = ->(*, payload) { events << payload[:content_item] }

    ActiveSupport::Notifications.subscribed(subscriber, "library.item_changed") do
      ContentItemAcceptor.accept!(item_id: @item.id, user: @user)
    end

    assert_equal [@item.id], events.map(&:id)
  end

  # ── Rolling back ──────────────────────────────────────────────────────────

  # Rollback needs no special case. It appends a version of its own, with no
  # agent behind it, so the mark stops being true rather than being cleared.
  test "rolling back clears the mark without anything resetting it" do
    original = @item.current_version.version_number
    agent_writes!
    assert_equal "unaccepted", @item.reload.ai_status

    ContentItemRestorer.call(content_item: @item, target_version_number: original, user: @user)

    assert_nil @item.reload.ai_status
    refute @item.current_version.awaiting_acceptance?
  end

  # ── The index row ─────────────────────────────────────────────────────────

  # A host draws a whole library and must not join content_versions to do it,
  # so the answer is denormalized — and has to be refreshed when an agent
  # writes, ContentVersionImporter included.
  test "an agent's write refreshes the index row" do
    agent_writes!

    assert_equal "unaccepted", NoteIndex.find_by(content_item_id: @item.id).ai_status
  end

  test "accepting refreshes it too" do
    agent_writes!
    ContentItemAcceptor.accept!(item_id: @item.id, user: @user)

    assert_nil NoteIndex.find_by(content_item_id: @item.id).ai_status
  end
end
