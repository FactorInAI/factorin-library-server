# frozen_string_literal: true

require "commonmarker"
require "marcel"
require "mcp"
# The web layer's frameworks. Bundler requires only what a host's Gemfile
# names, so the engine requires what it draws its pages with itself.
require "turbo-rails"
require "stimulus-rails"
require "importmap-rails"
require "view_component"
# An invitation's email (LibraryInvitationMailer): the railtie, so a host
# that loads only the frameworks it names still has Action Mailer.
require "action_mailer/railtie"
require "factorin_library/version"
require "factorin_library/routes"
require "factorin_library/engine"
require "factorin_library/storage"
require "factorin_library/brand"
require "factorin_library/library_access"
require "factorin_library/markdown_style"

# The library core, which every host runs, the self-hosted library server
# (library-server/) among them. Its code is this engine's app/, and no core
# file lives in a host.
module FactorinLibrary
  # What a host answers for the core, set once at boot:
  #
  #   FactorinLibrary.config.git_token = ->(git_source) { "..." }
  #   FactorinLibrary.config.redact_tokens = -> { ["..."] }
  #   FactorinLibrary.config.resolve_integration = ->(reference) { ... }
  #   FactorinLibrary.config.integration_type = "..."
  #   FactorinLibrary.config.reserved_slugs = %w[...]
  #   FactorinLibrary.config.storage = FactorinLibrary::Storage::Disk.new(root: "...")
  #   FactorinLibrary.config.storage_key_prefix = -> { "..." }
  #   FactorinLibrary.config.authenticate_bearer = ->(secret) { ... }
  #   FactorinLibrary.config.api_token_scopes = -> { %w[content:read ...] }
  #   FactorinLibrary.config.app_host = "..."
  #   FactorinLibrary.config.icon_host = "..."
  #   FactorinLibrary.config.parent_tool = "..."
  #   FactorinLibrary.config.parent_controller = "..."
  #   FactorinLibrary.config.closed_library_message = ->(library) { "..." }
  #   FactorinLibrary.config.mcp_allowed_origins = %w[https://...]
  #   FactorinLibrary.config.core_schema_additions = {columns: {...}, constraints: {...}}
  #   FactorinLibrary.config.mail_from = "Library <library@example.com>"
  #   FactorinLibrary.config.sends_mail = -> { ENV["SMTP_ADDRESS"].present? }
  #
  # and the library's size limits, each read from its environment variable
  # at boot with the default beside it (LIMITS), and settable here too.
  class Configuration
    # The library's size limits: the attribute, the environment variable
    # that sets it, and its default in bytes. A host's registry of limits
    # reads these rather than keeping numbers of its own.
    LIMITS = {
      # One attachment, by any route.
      attachment_max_bytes: ["FACTORIN_ATTACHMENT_MAX_BYTES", 500 * 1024 * 1024],
      # One note, prompt or skill file version's payload.
      version_max_bytes: ["FACTORIN_VERSION_MAX_BYTES", 10 * 1024 * 1024],
      # Text at or under this is kept in the version's payload rather than
      # in storage (AttachmentSchemaV1).
      attachment_inline_bytes: ["FACTORIN_ATTACHMENT_INLINE_BYTES", 8 * 1024],
      # Bytes carried inside one tool call, in or out.
      mcp_inline_bytes: ["FACTORIN_MCP_INLINE_BYTES", 8 * 1024 * 1024],
      # The largest file a browser is shown inline.
      preview_max_bytes: ["FACTORIN_PREVIEW_MAX_BYTES", 10 * 1024 * 1024],
      # The largest text attachment whose versions are diffed line by line
      # (ContentVersionDiffBuilder).
      text_diff_max_bytes: ["FACTORIN_TEXT_DIFF_MAX_BYTES", 1024 * 1024],
      # Every file of one folder upload together, a ZIP's entries counted
      # at their uncompressed sizes (FolderUploader).
      folder_upload_max_bytes: ["FACTORIN_FOLDER_UPLOAD_MAX_BYTES", 2 * 1024 * 1024 * 1024]
    }.freeze

    attr_accessor(*LIMITS.keys)

    # Where attachments' bytes are kept: a FactorinLibrary::Storage adapter.
    # The default is the one the environment names (Storage.from_env), built
    # when first asked for.
    attr_writer :storage

    def storage = @storage ||= Storage.from_env

    # Whether a disk store hands out upload and download URLs, and where they
    # point: the absolute URL under which the host routes
    # StorageTransfersController (PUT and GET {disk_transfer_url}/:token).
    # Setting it is the host's promise that the route is there, and it is the
    # one switch: with it a disk mints signed URLs as a bucket mints presigned
    # ones (Storage::Transfer), so the write tool offers its upload ticket and
    # the read tool a download URL; without it a disk mints none, and both
    # tools describe only the bytes inline. A bucket ignores it.
    # FACTORIN_DISK_TRANSFER_URL, or none.
    attr_accessor :disk_transfer_url

    # A segment every storage key starts with, so hosts sharing one bucket
    # never collide: a callable answering a string or nil, asked on every
    # key. None by default.
    attr_accessor :storage_key_prefix

    # The token a mirror sync authenticates with: a callable handed the
    # GitSource, answering a token or nil. Nil reads public repositories
    # anonymously. The default is the GH_TOKEN environment variable, the name
    # GitHub's own tools read.
    attr_accessor :git_token

    # What writes a change under a mirror to its repository, for a host that
    # does (MirrorReadOnly.write): an object answering `writes?(mirror)`,
    # whether changes under that mirror's root folder go to its repository,
    # and `write(mirror, user:, source:, attribution:, message:)`, which runs
    # its block (the change, made here) and puts what it changed in the
    # repository, raising to refuse it. None by default: a mirror is
    # read-only.
    attr_accessor :mirror_writer

    # Secrets GitRemote scrubs from every git failure besides the token that
    # authenticated it: a callable answering an array. The default is none.
    attr_accessor :redact_tokens

    # What an integration reference in a prompt's or a skill's requirement
    # declaration names: a callable handed the reference as the file writes
    # it (one locator and its URL, {"catalog" => "https://…"}), answering the
    # record it names or nil, which is a missing requirement. The default is
    # none: a host with no integrations skips integration references
    # entirely, leaving them in the file as written (RequirementsProjector).
    attr_accessor :resolve_integration

    # The class name a resolved integration has, which is the type of every
    # integration requirement row, resolved or not. Set with
    # resolve_integration, and nil without it.
    attr_accessor :integration_type

    # The first path segments a host serves besides the library's own, which
    # no library may take as its slug (Library.reserved_slugs). None by
    # default.
    attr_accessor :reserved_slugs

    # How a bearer secret becomes a credential: a callable handed the secret
    # a request presented, answering the credential it authenticates or nil.
    # A credential answers `user`, `can?(scope)` for a "resource:action"
    # grant, and `audit_id`, an identifier that is never the secret. The
    # default authenticates nothing.
    attr_accessor :authenticate_bearer

    # The grants a token can carry, "resource:action" strings in the order
    # the host lists them: an array, or a callable answering one. What an
    # endpoint advertises a tool needs is read in this order
    # (FactorinLibrary::ToolRegistry.scopes_for). None by default.
    attr_accessor :api_token_scopes

    # The host name the engine prints where it must name its host: a page's
    # absolute URL (ContentLinkResolver.app_url). Nil prints no URL.
    attr_accessor :app_host

    # The host serving the MCP server's icons (Mcp::ServerBranding.icons), the
    # engine's public files /icon.svg and the two web app manifest PNGs. Apart
    # from app_host because an endpoint may answer on a host that is not the
    # one serving them. Nil advertises no icons.
    attr_accessor :icon_host

    # The class every MCP tool the engine defines inherits from, by name, so
    # a host can put its own base between the engine's (FactorinLibrary::Tool)
    # and the tools, as Rails engines take a parent controller. A host's base
    # must inherit from FactorinLibrary::Tool.
    attr_accessor :parent_tool

    # The controller every page the engine serves inherits from, by name
    # (FactorinLibrary::ApplicationController), as parent_tool is for its
    # tools. It is the host's, and answers what the engine's pages ask of a
    # request: `current_user` (nil when nobody is signed in),
    # `authenticated?`, `request_authentication`, which sends a visitor who
    # is not signed in to sign in, and authentication required by default,
    # as Rails's authentication generator writes them. The host also routes
    # `login`, its sign-in page, and `session`, which a DELETE signs out of.
    # "ApplicationController" by default.
    attr_accessor :parent_controller

    # Why a library that is closed to writes (Library#read_only?) is closed,
    # as a tool tells the model: a callable handed the library, answering a
    # sentence. The default says only that it is.
    attr_accessor :closed_library_message

    # The origins a browser may call the MCP endpoint from, besides the
    # endpoint's own: an array of origins ("https://example.com"), or :any.
    # A request with no Origin header is not a browser's and is not asked.
    # None by default, which refuses a page on another site that would reach
    # a server on the person's own machine (DNS rebinding).
    attr_accessor :mcp_allowed_origins

    # What a host adds to the core's tables in its own migrations, which
    # FactorinLibrary::CoreSchema leaves out when it holds the host's tables
    # to the engine's migrations: `columns:`, a table's name to the names of
    # the columns the host adds to it (an index or a constraint on one of
    # them is the host's too), and `constraints:`, a table's name to the
    # names of the indexes and constraints the host puts on the core's own
    # columns. Anything else on a core table that the engine's migrations do
    # not build is a difference. None by default.
    attr_accessor :core_schema_additions

    # Where this code's source is, as AGPL section 13 asks a network server to
    # offer it: the public repository (FACTORIN_SOURCE_URL, else
    # PUBLIC_REPOSITORY), and the commit running (FACTORIN_SOURCE_REVISION,
    # which the build sets; none links to the repository itself). A fork
    # names its own. Every page links there (Layout::HeaderComponent), and
    # FactorinLibrary.source_link is the one URL.
    attr_accessor :source_url, :source_revision

    # The websiteUrl the MCP server reports (Mcp::ServerBranding): the source
    # at the running commit by default, so a person who reaches the server
    # only through an AI app is offered it too. A host whose own source is
    # not the engine's alone names its site instead.
    attr_writer :mcp_website_url

    def mcp_website_url = @mcp_website_url.presence || FactorinLibrary.source_link

    # What every page's <meta name="generator"> names: the library server,
    # for anyone surveying which software a site runs. Nil draws no tag, for
    # a host that is more than the server.
    attr_accessor :generator

    # Who the library's email is from (an invitation's): an address, with a
    # name if wanted, or a callable answering one. FACTORIN_MAIL_FROM, else
    # no-reply at app_host, else at localhost.
    attr_writer :mail_from

    def mail_from
      from = @mail_from.respond_to?(:call) ? @mail_from.call : @mail_from
      from.presence || ENV["FACTORIN_MAIL_FROM"].presence ||
        "#{Brand::PRODUCT_NAME} <no-reply@#{app_host.presence || "localhost"}>"
    end

    # Whether the host sends email at all, or a callable answering it. When
    # it does not, an invitation is made but not mailed: the forms say its
    # link is handed over from People, and there is nothing to resend.
    attr_writer :sends_mail

    def sends_mail? = !!(@sends_mail.respond_to?(:call) ? @sends_mail.call : @sends_mail)

    def initialize
      @git_token = ->(_git_source) { ENV["GH_TOKEN"].presence }
      @redact_tokens = -> { [] }
      @mirror_writer = nil
      @resolve_integration = nil
      @integration_type = nil
      @reserved_slugs = [].freeze
      @storage = nil
      @storage_key_prefix = -> {}
      @disk_transfer_url = ENV["FACTORIN_DISK_TRANSFER_URL"].presence
      @authenticate_bearer = ->(_secret) {}
      @api_token_scopes = [].freeze
      @app_host = nil
      @icon_host = nil
      @parent_tool = "FactorinLibrary::Tool"
      @parent_controller = "ApplicationController"
      @closed_library_message = ->(_library) { "the library is closed to changes" }
      @sends_mail = true
      @mcp_allowed_origins = [].freeze
      @core_schema_additions = {columns: {}, constraints: {}}.freeze
      @source_url = ENV["FACTORIN_SOURCE_URL"].presence || PUBLIC_REPOSITORY
      @source_revision = ENV["FACTORIN_SOURCE_REVISION"].presence
      @mcp_website_url = nil
      @generator = "#{Brand::PRODUCT_NAME} library server"
      LIMITS.each do |name, (variable, default)|
        value = ENV[variable].to_s.strip
        public_send(:"#{name}=", value.empty? ? default : Integer(value))
      end
    end
  end

  def self.config = @config ||= Configuration.new

  # The public repository of the library core and the server that runs it.
  PUBLIC_REPOSITORY = "https://github.com/FactorInAI/factorin-library-server"

  # The source of the code running, at its commit where the build said which
  # (Configuration#source_url, #source_revision): a GitHub tree URL, or the
  # repository's own.
  def self.source_link
    url = config.source_url.to_s.delete_suffix("/").delete_suffix(".git")
    revision = config.source_revision.to_s.strip
    revision.match?(/\A[\w.\-\/]+\z/) ? "#{url}/tree/#{revision}" : url
  end

  # The host's attachment storage adapter (Configuration#storage).
  def self.storage = config.storage

  # The credential a bearer secret authenticates, or nil
  # (Configuration#authenticate_bearer). A blank secret is never asked about.
  def self.authenticate_bearer(secret)
    return if secret.blank?

    config.authenticate_bearer&.call(secret)
  end

  # Every grant a token can carry, in the host's order
  # (Configuration#api_token_scopes).
  def self.api_token_scopes
    scopes = config.api_token_scopes
    Array(scopes.respond_to?(:call) ? scopes.call : scopes).map(&:to_s)
  end

  # The class the engine's MCP tools inherit from (Configuration#parent_tool).
  def self.parent_tool = config.parent_tool.to_s.constantize

  # The class the engine's controllers inherit from
  # (Configuration#parent_controller).
  def self.parent_controller = config.parent_controller.to_s.constantize
end
