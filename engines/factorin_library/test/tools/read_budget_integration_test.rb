# frozen_string_literal: true

require "test_helper"

# The budget where it actually has to work: on the read itself, so a model
# walking a listing is answered in the result it is reading rather than in
# instructions it saw once, or never.
class ReadBudgetIntegrationTest < ActiveSupport::TestCase
  BODY = "The plan for the quarter, read on purpose."

  setup do
    @user = create_user!("reader")
    @library = create_library!(name: "Budgeted", owner: @user)
    folder = create_folder!(library: @library, name: "tasks")
    @item = create_note!(library: @library, folder: folder, name: "Plan.md", body: BODY, user: @user).content_item
    # A person's own connection, which a host meters: no host exempts it.
    @context = tool_context(@user, scopes: %w[content:read content:write])
    @cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown { Rails.cache = @cache }

  def read = ContentItems::ReadTool.call(id: @item.id, server_context: @context)

  def text_of(response) = response.content.map { it[:text] }.join

  test "an ordinary read carries no notice" do
    assert_includes text_of(read), BODY
    refute_includes text_of(read), "read on demand"
  end

  test "past the warn line the file still arrives, with the notice beside it" do
    Mcp::ReadBudget::MAX_READS_WARN.times { read }
    response = read

    assert_includes text_of(response), BODY, "a warning must not cost the model its answer"
    assert_includes text_of(response), "stop and tell the user to export one"
    assert_equal 2, response.content.size, "the notice is its own block, not spliced into the payload"
  end

  test "past the error line the file does not arrive at all" do
    Mcp::ReadBudget::MAX_READS_ERROR.times { read }
    response = read

    refute_includes text_of(response), BODY
    assert_includes text_of(response), "Further reads are refused for now"
  end

  # A copy attempt should read as one in the log, not as a run of ordinary
  # reads that happened to be numerous.
  test "a refused read is recorded as a rejection" do
    Mcp::ReadBudget::MAX_READS_ERROR.times { read }
    read

    assert_kind_of FactorinLibrary::Tool::ReadBudgetError, @context.audit.rejected
  end

  # Listings are how an agent finds the one thing it needs; charging for them
  # would meter the half of the behavior we want.
  test "listing is not metered" do
    Mcp::ReadBudget::MAX_READS_ERROR.times do
      ContentItems::TreeTool.call(server_context: @context, library: @library.slug)
    end

    assert_includes text_of(read), BODY
  end
end
