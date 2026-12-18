# frozen_string_literal: true

require "test_helper"

# The context every MCP tool is handed carries no MCP gem dependency, so it is
# unit-testable without a request or the transport: exactly the point of
# wrapping the opaque hash.
#
# The spine: every call resolves exactly one library before it does anything,
# and ToolContext#library! is where. An id is an address, `library` is the
# address of last resort, and a call that names both must name the same one.
#
# The world, built here: @admin owns two libraries, Harbor and Lighthouse
# (@one and @company), and @user is a member of both. @other owns a third,
# @theirs, which @user does not reach.
module FactorinLibrary
  class ToolContextTest < ActiveSupport::TestCase
    setup do
      @admin = create_user!("admin")
      @one = create_library!(name: "Harbor Context", owner: @admin)
      @company = create_library!(name: "Lighthouse Context", owner: @admin)
      @user = create_user!("member")
      add_member!(@one, @user)
      add_member!(@company, @user)
      @item = create_note!(library: @one, name: "Tides.md", user: @admin).item

      @other = create_user!("other")
      @theirs = create_library!(name: "Their Context", owner: @other)
      @their_item = create_note!(library: @theirs, name: "Theirs.md", user: @other).item
    end

    def context(user: @user, **) = tool_context(user, **)

    # ── The credential ──────────────────────────────────────────────────────

    test "the permission gates ask the credential" do
      refute context(scopes: []).can_write_content?
      refute context(scopes: []).can_read_content?

      reader = context(scopes: %w[content:read])
      assert reader.can_read_content?
      refute reader.can_write_content?
    end

    test "granting the content scopes satisfies the gates" do
      ctx = context(scopes: %w[content:read content:write])
      assert ctx.can_write_content?
      assert ctx.can_read_content?
    end

    # ── The content scope ───────────────────────────────────────────────────

    # Every JSON-RPC method builds a context, including the handshake, which
    # never looks at content: a callable scope is built only when a tool asks
    # for it, and at most once.
    test "a callable content scope is resolved lazily and once" do
      calls = 0
      scope = ContentItem.where(library: @one)
      ctx = context(content_scope: -> { (calls += 1) && scope })
      assert_equal 0, calls

      ctx.content_scope
      ctx.content_scope
      assert_equal 1, calls
    end

    test "find_content! loads through the scope" do
      assert_equal @item, context.find_content!(@item.id)
    end

    test "find_content! raises for an item outside the scope" do
      assert_raises(ActiveRecord::RecordNotFound) { context.find_content!(@their_item.id) }
    end

    test "find_row! finds a file or a folder by one id, and nothing the person cannot reach" do
      folder = create_folder!(library: @one, name: "charts")

      assert_equal @item, context.find_row!(@item.id)
      assert_equal folder, context.find_row!(folder.id)
      error = assert_raises(ActiveRecord::RecordNotFound) { context.find_row!(@their_item.id) }
      assert_includes error.message, @their_item.id.to_s
    end

    test "resolve_folder! is nil for the library root and refuses a folder the person cannot reach" do
      folder = create_folder!(library: @one, name: "charts")
      theirs = create_folder!(library: @theirs, name: "their-charts")

      assert_nil context.resolve_folder!(nil)
      assert_nil context.resolve_folder!("")
      assert_equal folder, context.resolve_folder!(folder.id)
      assert_raises(ActiveRecord::RecordNotFound) { context.resolve_folder!(theirs.id) }
    end

    # ── Resolving the library ───────────────────────────────────────────────

    test "an id in the call decides the library" do
      assert_equal @one, context.library!(of: @item)
    end

    test "the library argument is honored when there is no id" do
      assert_equal @company, context.library!(@company.slug)
    end

    test "an id and a library that disagree are refused, describing the row" do
      error = assert_raises(ArgumentError) { context.library!(@company.slug, of: @item) }
      assert_includes error.message, @company.slug
      assert_includes error.message, @one.slug
      assert_includes error.message, "content item #{@item.id}"
    end

    test "an id and a library that agree resolve, case-insensitively" do
      assert_equal @one, context.library!(@one.slug.upcase, of: @item)
    end

    test "a library the person cannot reach is refused as not found, naming what is" do
      error = assert_raises(ActiveRecord::RecordNotFound) { context.library!(@theirs.slug) }
      assert_includes error.message, @one.slug
      assert_includes error.message, @company.slug
    end

    test "with several reachable and nothing named, the call is refused naming them" do
      error = assert_raises(ArgumentError) { context.library! }
      assert_includes error.message, "several are reachable"
      assert_includes error.message, @one.slug
      assert_includes error.message, @company.slug
    end

    test "with exactly one reachable it is inferred" do
      invited = create_user!("invited")
      add_member!(@one, invited)

      assert_equal @one, context(user: invited).library!
    end

    test "whatever resolves is recorded on the audit" do
      ctx = context
      ctx.library!(@company.slug)
      assert_equal @company, ctx.audit.library
    end

    test "a folder in another reachable library is a valid address" do
      folder = create_folder!(library: @company, name: "shared")
      assert_equal @company, context.library!(of: folder)
    end

    test "the write refusal is per library, not per connection" do
      ctx = context
      @one.stub(:read_only?, true) do
        error = assert_raises(FactorinLibrary::Tool::ReadOnlyLibraryError) do
          FactorinLibrary::Tool.send(:writable_library!, ctx, nil, of: @one.content_items.first)
        end
        assert_includes error.message, @one.slug
      end
      assert_equal @company, FactorinLibrary::Tool.send(:writable_library!, ctx, @company.slug)
    end

    # ── What a host answers ─────────────────────────────────────────────────

    test "a connection has no default library, is metered, and has no references" do
      ctx = context
      assert_nil ctx.default_library
      refute ctx.read_budget_exempt?
      assert_nil ctx.references.find(@their_item.id)
      refute ctx.references.covers?(@their_item)
    end
  end
end
