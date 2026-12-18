# frozen_string_literal: true

module FactorinLibrary
  # The base of every MCP tool. Tools NEVER touch ContentItem / ContentVersion
  # directly — they authorize, then delegate to the services (NoteManager,
  # FolderManager, ContentVersionImporter, LibrarySearcher) which own schema
  # validation, version and index updates, and the change events.
  #
  # The engine's tools inherit from FactorinLibrary.parent_tool, which is this
  # class unless a host puts a base of its own between, for its own tools.
  #
  # Error surface:
  #   - Validation / not-found / bad-input  -> returned as a tool *result* with
  #     isError set ("Error: ..."). These are recoverable: the model sees the
  #     message and can fix the payload and retry, and the host sees that the
  #     call failed rather than reading an error as an answer. `recover` wraps a
  #     tool body to do this.
  #   - A scope the token was not granted   -> refused before the tool runs
  #     where the endpoint can answer with the MCP spec's step-up challenge
  #     (`required_scope` is what it reads). Inside the tool the same check
  #     *raises* (PermissionError) as the backstop for an endpoint with no
  #     step-up to take.
  #
  # The mcp gem passes server_context through opaquely; the endpoint hands
  # every tool a FactorinLibrary::ToolContext (or a host's subclass of one),
  # so tools read `ctx.current_user` etc. rather than indexing a raw hash.
  #
  # The errors are raised as `self::…`, so a host's base may subclass one
  # under its own name and every tool beneath it raises that: the name a
  # host's request log records is the host's own.
  #
  # Every tool declares all four behavior hints, `open_world_hint: false`
  # included. The gem defaults that one to TRUE, and a client reads it as "this
  # reaches systems I cannot reason about" when deciding what to confirm with the
  # user — so leaving it off makes a note-rename look as unpredictable as an
  # outbound API call. Nothing here leaves the person's own library.
  class Tool < MCP::Tool
    class PermissionError < StandardError; end

    # A connection that has read more than reading on demand needs. Recorded on
    # the audit capture so a copy attempt is visible as one rather than as a run
    # of ordinary reads; never raised, since the refusal is text the model relays.
    class ReadBudgetError < StandardError; end

    # A structured refusal the person can act on: surfaced to the model as
    # text, never raised as a protocol error the way a missing permission is.
    # Its message is the host's where the host has the reason (a library
    # closed to writes, a capability the host withholds).
    class Refusal < StandardError; end

    # A library closed to writes (Library#read_only?), or a write where the
    # member's role does not write. Refused per call, against the library the
    # call resolved, rather than per connection: one closed library must not
    # kill a connection that also reaches an open one.
    class ReadOnlyLibraryError < Refusal; end

    # What a member is told when a write lands where their role does not write.
    # It names what would have worked, since that is what the model can act on:
    # the shelf (factorin_list_libraries) lists those folders with their ids.
    ROLE_READ_ONLY_MESSAGE = "your role in this library does not write here. " \
      "You can write only in the folders you were granted a writing role on."

    # Recoverable service errors surfaced to the model as text rather than
    # raised. A host's base adds its own (.recoverable_errors).
    RECOVERABLE = [
      Refusal,
      # Moving a folder across a skill boundary is refused, and the model can act
      # on that — move the skill itself, or move the files one at a time.
      FolderManager::SkillBoundaryError,
      ContentVersionImporter::ImportError,
      # A write into a mirror. The model can act on it: the message names the
      # repository, and the way to change those bytes is a commit and a sync.
      MirrorReadOnly::Error,
      # A write over a version the model never read. It reads the file again
      # and reapplies its change.
      VersionGuard::Stale,
      ContentItemRestorer::RollbackError,
      RoleGuard::Refused,
      ActiveRecord::RecordNotFound,
      ActiveRecord::RecordInvalid,
      ArgumentError
    ].freeze

    class << self
      # Declares a tool's name from the bare noun, prefixed with the brand's
      # machine register (FactorinLibrary::Brand::MCP_TOOL_NAMESPACE).
      #
      # Every tool goes through this rather than spelling "factorin_" out, for the
      # reason the namespace exists at all: a model picks a tool by reading its
      # name against whatever its host already offers, so the prefix is what keeps
      # `search` and `write_scratchpad` from arguing with the host's own features
      # for those words. A prefix spelled by hand in twenty files is a prefix that
      # drifts in one of them, and nothing about a tool that is merely named
      # oddly fails — the model just picks the other one.
      def namespaced_tool_name(bare)
        tool_name "#{Brand::MCP_TOOL_NAMESPACE}#{bare}"
      end

      # The grant a token must hold to call this tool, one of the host's
      # FactorinLibrary.api_token_scopes. Declared on the class rather than only
      # checked in #call so an endpoint can refuse a call before the tool runs:
      # a refusal from inside a tool reaches the AI app as a bare "Internal
      # error", while one at the door is a 403 it knows how to answer.
      def required_scope(scope = nil)
        scope ? @required_scope = scope : @required_scope
      end

      # The errors #recover turns into text. A host's base adds its own.
      def recoverable_errors = RECOVERABLE

      # Every tool wears the server's mark unless it declares its own. A client
      # that lists tools one by one (VS Code, Cursor) shows an icon per tool,
      # and a tool with none sits unbranded beside the host's own — the same
      # contest the factorin_ namespace exists to win, on the other axis.
      # `icons_value` is what the gem's Tool#to_h reads.
      def icons_value = super || Mcp::ServerBranding.icons

      # The title twice: the top-level `title` is the current spec's, and
      # `annotations.title` the older one's, which is the one Claude's directory
      # listing reads — without it every tool is flagged "Missing title
      # annotation". Copied from the one declaration, so the two never differ.
      def to_h
        hash = super
        if hash[:annotations] && title_value
          hash[:annotations] = hash[:annotations].reverse_merge(title: title_value)
        end
        hash
      end

      # Every input schema is closed. The gem validates arguments against the
      # schema before a tool runs, and an argument the schema does not name would
      # otherwise reach the tool's keyword list and raise there, which the gem
      # reports as a bare "Internal error". Closed, a model sending a name the
      # schema does not have (content_item_id, say) gets a result naming the
      # argument it got wrong, and can retry.
      def input_schema(value = NOT_SET)
        value = {additionalProperties: false}.merge(value) if value.is_a?(Hash)
        super
      end

      private

      def text(str)
        MCP::Tool::Response.new([{type: "text", text: str}])
      end

      # A result that is data: the hash as structuredContent for a host that
      # reads the declared outputSchema, and `str` as the text a model reads.
      # The text defaults to the same hash as JSON; a tool whose answer reads
      # better as lines (search, list) passes its own.
      def json(hash, str = hash.to_json)
        MCP::Tool::Response.new([{type: "text", text: str}], structured_content: hash)
      end

      # A result the model can act on, flagged as a failed call (isError).
      def error_text(str)
        MCP::Tool::Response.new([{type: "text", text: str}], error: true)
      end

      # An image the model can actually look at, rather than a base64 string it
      # has to be told is a picture.
      def image(base64, mime_type)
        MCP::Tool::Response.new([{type: "image", data: base64, mimeType: mime_type}])
      end

      # Wraps a tool body, converting recoverable service errors into a text
      # response the model can act on. Permission errors are NOT caught here.
      #
      # The rejection is noted on the request's audit (ToolContext#audit) so a
      # model retrying against a bad id is not recorded as a run of successful
      # reads. No result text is read for that; the rescue site knows the
      # class.
      def recover(ctx)
        yield
      rescue *recoverable_errors => e
        ctx.audit.rejected = e
        message = e.is_a?(ActiveRecord::RecordNotFound) ? RecordNotFoundMessage.for(e) : e.message
        error_text("Error: #{message}")
      end

      def authorize_read!(ctx)
        raise self::PermissionError, "token is not granted content:read" unless ctx.can_read_content?
      end

      # A grant other than the content ones, asked of the credential.
      def authorize_scope!(ctx, scope = required_scope)
        raise self::PermissionError, "token is not granted #{scope}" unless ctx.credential.can?(scope)
      end

      # Wraps a tool body that returns FILE CONTENT, metering it against
      # Mcp::ReadBudget: past the warn line the notice rides back on the file the
      # connection crossed on, past the error line the file is not returned at
      # all.
      #
      # Only the content-returning reads use this, not the listings — the
      # reasoning is in FactorinLibrary::LibraryAccess. Called rather than
      # inherited so that a new tool is metered by someone deciding it should
      # be, the way authorize_read! works: a tool that quietly acquires a budget
      # because of what it subclasses is a tool nobody reviewed for one.
      def with_read_budget(ctx)
        verdict = Mcp::ReadBudget.record(ctx)
        if verdict.refuse?
          ctx.audit.rejected = self::ReadBudgetError.new
          return error_text(Mcp::ReadBudget.refusal(verdict.count))
        end

        response = yield
        verdict.warn? ? append_text(response, Mcp::ReadBudget.warning(verdict.count)) : response
      end

      # Adds a line to a response without disturbing what is already in it. A
      # second content block rather than string concatenation: a read may answer
      # with an image (Attachments::Reader), and there is no text there to
      # append to.
      def append_text(response, str)
        MCP::Tool::Response.new(response.content + [{type: "text", text: str}],
          error: response.error?, structured_content: response.structured_content, meta: response.meta)
      end

      # The permission gate, and — once a tool has resolved its library — the
      # gate against that library being closed to writes.
      #
      # A closed library can be read; it cannot be changed. That is returned as
      # recoverable text rather than raised, because unlike a missing scope it
      # is something the person may be able to fix, and the model should say so
      # rather than report a protocol error. The shelf marks such a library
      # read-only, so a model that read its instructions knows before it tries.
      #
      # A member whose library role writes passes here on an open library: what
      # their role reaches is asked by the service that does the write
      # (RoleGuard), with the action it really performs, and comes back as an
      # error the model reads (#recover). Anyone else (a Viewer, a custom
      # member) writes only where a grant raises their role, so they are asked
      # about the row (#row_writable?) before the service is.
      def authorize_write!(ctx, library = nil, of: nil, into: nil)
        raise self::PermissionError, "token is not granted content:write" unless ctx.can_write_content?
        return unless library

        return if ctx.reachable.writable?(library)
        return if row_writable?(ctx, library, of: of, into: into)

        # Two reasons, and the person can only fix one of them: a closed
        # library is the host's to reopen (its text says how), and a role is
        # what it is until an admin changes it or grants a folder.
        reason = library.read_only? ? FactorinLibrary.config.closed_library_message.call(library) : ROLE_READ_ONLY_MESSAGE
        raise self::ReadOnlyLibraryError, "#{library.name} (library: #{library.slug}) is read-only: #{reason}"
      end

      # Resolves the library a write lands in (ToolContext#library!) and
      # refuses if it cannot be written. Every write tool calls this, so the
      # resolution and the refusal happen once, in one order, for all of them.
      #
      # `of:` is the row being changed, `into:` the folder something new is
      # created in (nil is the library root). A member whose library role writes
      # is asked about the library and nothing finer; anyone else is asked about
      # the row, through ContentAccess — the same question a page asks.
      def writable_library!(ctx, slug = nil, of: nil, into: nil)
        ctx.library!(slug, of: of || into).tap { |library| authorize_write!(ctx, library, of: of, into: into) }
      end

      # The far end of a move: the folder a row is moved into, nil for the
      # library root. Called after #writable_library! has cleared the row itself,
      # so a move under a grant is authorized at both ends before anything
      # changes.
      def writable_destination!(ctx, library, folder)
        authorize_write!(ctx, library, into: folder)
      end

      # What a member whose library role does not write may still write is
      # ContentAccess's answer about one row, which reads their effective role
      # on it — #editable? for a row being changed, #accepts_children? for a
      # folder being created in. The library root is neither: no grant sits on
      # it, so a write with no folder is a library role's. Nothing is written
      # in a closed library, which ContentAccess answers too.
      def row_writable?(ctx, library, of:, into:)
        return false unless ctx.reachable.member?(library)

        if of
          ContentAccess.for(ctx.current_user, of).editable?
        elsif into
          ContentAccess.for(ctx.current_user, into).accepts_children?
        else
          false
        end
      end

      # The `library` argument every tool that can be called without an id
      # declares — one name, one value space (the slug), one description. A tool
      # whose required arguments include an id does not take it: the row already
      # knows its library, so the argument would be dead in every invocation.
      def library_property
        {
          type: "string",
          description: "Slug of the library to work in, as listed at connection time or by factorin_list_libraries. " \
            "Omit it when an id in this call already names the library, or when only one library is reachable."
        }
      end

      # The `base_version` argument every tool that changes an existing file
      # declares: the version the model read, so its change lands only on
      # what it read (VersionGuard). One name and one description, as
      # factorin_read's answer names it.
      def base_version_property
        {
          type: "integer",
          minimum: 1,
          description: "The file's version as factorin_read returned it. With it, a write to a file that has changed since " \
            "writes nothing and answers with who changed it, so a change you have not read is kept."
        }
      end

      # A base version sent for a folder or a skill names nothing: only a
      # file has versions to have read.
      def refuse_base_version!(folder, base_version)
        return if base_version.nil?

        raise ArgumentError, "base_version is a file's version; #{folder.path} is a #{folder.skill? ? "skill" : "folder"}. Omit it."
      end

      # The `message` argument every tool that writes a version declares: what
      # the change is for, in a line, kept beside that version in the file's
      # history the way a commit message is. Optional, because a write is
      # complete without one.
      def message_property
        {
          type: "string",
          maxLength: ContentVersion::MESSAGE_MAX_LENGTH,
          description: "A short line on what this change is for, shown beside it in the file's history " \
            "(e.g. \"Rewrote the pricing section\"). Optional."
        }
      end
    end
  end
end
