# frozen_string_literal: true

module FactorinLibrary
  # The per-request context an MCP endpoint hands to every tool. The mcp gem
  # passes server_context through opaquely; wrapping it here means tools never
  # reach into a raw hash and can be unit-tested without a request.
  #
  # It carries what the library's tools need and nothing more:
  # - current_user / credential — identity and the permission gate
  #                               (credential.can?)
  # - content_scope             — the ContentItem relation spanning every
  #                               library the person can reach, so a tool can
  #                               only ever reach items the credential's
  #                               person reaches
  # - audit                     — what the request learned about itself (the
  #                               library it resolved, the row it worked on,
  #                               a rejection), for a host that records it
  #
  # A host subclasses it to add what its own tools need (state its own
  # tools read), and overrides the questions below that a host
  # answers: #default_library, #read_budget_exempt?, #references,
  # #version_source and #attribution.
  #
  # The spine: every call resolves exactly one library before it does anything —
  # from the row it addresses, from the `library` argument, or by inference — and
  # #library! is the one place that happens. There is no library on the
  # credential and none in the URL; reaching a library IS resolving it here.
  class ToolContext
    # What a request learned about itself, kept for nobody: the audit a
    # context has when its endpoint records none. A host's request log
    # answers the same three writers.
    class Audit
      attr_accessor :library, :target, :rejected
    end

    # The rows a person may read outside the libraries they reach: none, in a
    # host that adds no shelf of its own (#references).
    module NoReferences
      def self.find(_id) = nil

      def self.covers?(_row) = false
    end

    attr_reader :current_user, :credential, :audit

    # `content_scope` is a relation or a callable returning one (#content_scope).
    # `audit` defaults to one nothing reads, so a tool can be unit-tested
    # without a request.
    def initialize(current_user:, credential:, content_scope: nil, audit: nil)
      @current_user = current_user
      @credential = credential
      @content_scope = content_scope || -> { reachable.content_items.active }
      @audit = audit || Audit.new
    end

    # Accepts either a relation or a callable that returns one, and resolves a
    # callable at most once. An endpoint passes a callable because every
    # JSON-RPC method builds a context — including `initialize` and
    # `tools/list`, which return static tool definitions and never look at
    # content. Building the scope eagerly would put that work on the handshake, which
    # is the one request whose latency decides whether the model sees any tools
    # at all (a slow tools/list registers zero tools while still reporting the
    # server "connected").
    def content_scope
      @resolved_content_scope ||= @content_scope.respond_to?(:call) ? @content_scope.call : @content_scope
    end

    # The one definition of which libraries this person can reach.
    def reachable = @reachable ||= ReachableLibraries.for(current_user)

    # The permission gate.
    def can_write_content? = credential.can?("content:write")

    def can_read_content? = credential.can?("content:read")

    # Loads a reachable file, raising RecordNotFound if the person does not
    # reach it (caught by tools and surfaced to the model as text).
    def find_content!(id) = content_scope.find(id)

    # Folders the person can reach. A folder is always owned by exactly one
    # library, so this is a plain library scope.
    def folder_scope = reachable.folders.active

    def find_folder!(id) = folder_scope.find(id)

    # Loads a reachable file or folder by an id that may be either — the tools
    # that act on anything in a library (read, move, archive) take one `id`.
    # Both halves draw UUIDs from one space, so the file is tried first.
    def find_row!(id)
      content_scope.find_by(id: id) || folder_scope.find_by(id: id) ||
        raise(ActiveRecord::RecordNotFound, "nothing you can reach in the library has id #{id}")
    end

    # Resolves an optional folder argument: nil means the library root, which is a
    # legitimate destination rather than a missing one. Which library the folder
    # belongs to is #library!'s question — hand the folder over as `of:` and it
    # is checked against the `library` argument there.
    def resolve_folder!(id)
      return nil if id.blank?

      find_folder!(id)
    end

    # The library a call operates on. One resolution point, one refusal point,
    # every tool. Ordered:
    #
    #   1. a row addressed by an id (`of:`) — a folder or item resolves to exactly
    #      one library, so naming it again adds nothing; when `library` is given
    #      as well the two must agree, else the call is refused (a tool given a
    #      library and a folder cannot straddle two of them)
    #   2. the `library` argument — a slug, because it is the only identifier a
    #      model can obtain: the shelf lists it and the URL bar shows it
    #   3. inference — the host's default (#default_library), else the only
    #      reachable one
    #   4. refuse, naming what is reachable. Never a silent default: writing a
    #      note into the wrong library is not recoverable by the model.
    #
    # Whatever resolves is recorded on the audit, so one write serves every
    # tool and a request log is attributed to the library the call actually
    # touched.
    def library!(slug = nil, of: nil)
      library = if of
        library_of(of).tap do |owner|
          if slug.present? && !same_slug?(owner, slug)
            raise ArgumentError,
              "library #{slug.inspect} does not hold #{describe(of)}, which belongs to #{owner.slug.inspect}. " \
              "Omit library, or name the one the id is in."
          end
        end
      elsif slug.present?
        reachable.find!(slug)
      else
        default_library || reachable.one ||
          raise(ArgumentError, "library is required: several are reachable, and none was named. Reachable: #{reachable.describe}.")
      end

      audit.library = library
      library
    end

    # The library a call that names none works in, when the caller has one of
    # its own. A connection has none: a call that could mean several libraries
    # is refused (#library!). A host whose own agents work in one library
    # answers it.
    def default_library = nil

    # Whether this caller's reads are metered (Mcp::ReadBudget). Every
    # connection's are; a host exempts its own agents, whose reading is the
    # work.
    def read_budget_exempt? = false

    # Rows the person may read outside the libraries they reach, as a
    # read finds them: an object answering `find(id)` (the row, or nil) and
    # `covers?(row)`. None by default (NoReferences).
    def references = NoReferences

    # The ContentVersion source every write through a tool records: the
    # surface it came through. A host whose own agents write through these
    # tools tells their writes apart here.
    def version_source = "mcp"

    # Who wrote it beyond the user and the source, as the host records it
    # (ContentVersion.attribution_columns), passed down to the version unread.
    # None by default.
    def attribution = nil

    # Who a write is by, as every write tool hands it to a manager: the
    # person, the source and the host's attribution. `message` is the write's
    # own account of what it is for, when the caller gave one.
    def written_by(message: nil)
      {user: current_user, source: version_source, attribution: attribution, message: message.to_s.strip.presence}
    end

    private

    # A ContentItem or a Folder carries its library; a facade over one of them
    # answers through its row.
    def library_of(row)
      row = row.content_item if row.respond_to?(:content_item)
      row = row.folder if row.is_a?(::Skill)
      row.library
    end

    def same_slug?(library, slug) = library.slug.casecmp?(slug.to_s.strip)

    def describe(row)
      row = row.content_item if row.respond_to?(:content_item)
      "#{row.class.name.underscore.humanize.downcase} #{row.id}"
    end
  end
end
