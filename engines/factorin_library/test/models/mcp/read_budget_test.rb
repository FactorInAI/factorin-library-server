# frozen_string_literal: true

require "test_helper"

# The layer that answers a model already mid-loop: a nudge in the tool result
# it is reading, and a refusal once the reading stopped being reading.
class Mcp::ReadBudgetTest < ActiveSupport::TestCase
  # A context whose host exempts it (ToolContext#read_budget_exempt?), as a
  # host exempts its own agents.
  class ExemptContext < FactorinLibrary::ToolContext
    def read_budget_exempt? = true
  end

  setup do
    @user = create_user!("reader")
    @credential = bearer_credential(@user, scopes: %w[content:read])
    # A host's test cache may be a null_store, which counts nothing — the
    # whole point of this test is the counting — so it is set here, whatever
    # the host's default.
    @cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown { Rails.cache = @cache }

  def ctx(credential: @credential)
    tool_context(@user, credential: credential, content_scope: ContentItem.none)
  end

  def record_times(n, context)
    (1..n).map { Mcp::ReadBudget.record(context) }.last
  end

  test "an ordinary read says nothing" do
    verdict = Mcp::ReadBudget.record(ctx)

    refute verdict.warn?
    refute verdict.refuse?
    assert_equal 1, verdict.count
  end

  test "crossing the warn line asks the model to stop, without refusing it" do
    context = ctx
    verdict = record_times(Mcp::ReadBudget::MAX_READS_WARN + 1, context)

    assert verdict.warn?
    refute verdict.refuse?, "a warning is a sentence, not a wall"
  end

  # Saying it on all eighty reads between the two lines is the surest way to
  # teach a model the sentence is boilerplate, and spends more context on the
  # complaint than on the answer.
  test "the notice repeats every MAX_READS_WARN reads, not on every one" do
    warn_at = (1..Mcp::ReadBudget::MAX_READS_ERROR)
      .select { Mcp::ReadBudget::Verdict.new(count: it).warn? }
    step = Mcp::ReadBudget::MAX_READS_WARN

    assert_equal step + 1, warn_at.first, "the first notice is the read that crosses the line"
    assert_equal [step], warn_at.each_cons(2).map { it[1] - it[0] }.uniq
  end

  # A threshold of 1 is a legitimate setting, and the obvious spelling of the
  # interval (count % step == 1) silently never fires there.
  test "a threshold of one warns on every read rather than on none" do
    assert Mcp::ReadBudget.notice_due?(2, step: 1)
    assert Mcp::ReadBudget.notice_due?(3, step: 1)
  end

  test "crossing the error line refuses, and stops warning" do
    context = ctx
    verdict = record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, context)

    assert verdict.refuse?
    refute verdict.warn?, "a refusal replaces the warning rather than joining it"
  end

  # Two clients connected at once are two agents, and one of them walking the
  # library says nothing about the other.
  test "each credential is metered on its own" do
    record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, ctx)

    other = bearer_credential(@user, scopes: %w[content:read])
    assert_equal 1, Mcp::ReadBudget.record(ctx(credential: other)).count
  end

  # A credential with nothing to key on is not metered, rather than being
  # lumped together with every other such call.
  test "a credential with no audit id is not metered" do
    credential = bearer_credential(@user, scopes: %w[content:read], audit_id: nil)

    verdict = record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, ctx(credential: credential))

    refute verdict.refuse?
    assert_equal 0, verdict.count
  end

  # A host's own agent: it has no client to copy into, and its reading is the
  # work rather than a detour around it.
  test "a context the host exempts is not metered" do
    context = ExemptContext.new(current_user: @user, credential: @credential, content_scope: ContentItem.none)
    verdict = record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, context)

    refute verdict.refuse?
    assert_equal 0, verdict.count
  end

  # Refusing reads because a counter is unavailable would break the product to
  # enforce a nudge.
  test "a cache that counts nothing meters nothing" do
    Rails.cache = ActiveSupport::Cache::NullStore.new

    refute record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, ctx).refuse?
  end

  test "the window expires, so a long session is not punished for an old burst" do
    context = ctx
    record_times(Mcp::ReadBudget::MAX_READS_ERROR + 1, context)

    travel Mcp::ReadBudget::READ_WINDOW + 1.minute do
      assert_equal 1, Mcp::ReadBudget.record(context).count
    end
  end
end
