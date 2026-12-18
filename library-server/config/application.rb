require_relative "boot"

require "rails"
require "active_record/railtie"
require "active_job/railtie"
# The MCP endpoint (McpController), the sign-in page and the library's pages,
# which the engine serves in its own layout.
require "action_controller/railtie"
# The library's tree, kept current by a stream as the library changes
# (LibraryTreeBroadcaster). Its adapter is config/cable.yml's.
require "action_cable/engine"
# An invitation's email (LibraryInvitationMailer), the engine's.
require "action_mailer/railtie"

# The library core's engine (factorin_library) is in the Gemfile, so this
# loads it and Rails adds its app/ directories to the autoload paths.
Bundler.require(*Rails.groups)

# The self-hosted library server, as small as a Rails host can be: Active
# Record, Active Job, the library's MCP endpoint, a sign-in page and the
# shared library core, whose web layer draws the library's pages. It supplies
# what a host must — a login identity (User), a credential (AccessToken), a
# session (Authentication), base classes and a stylesheet build — and loads
# the core from the engine, and from nowhere else.
module LibraryServer
  # Whether the server is reached over HTTPS: always, unless DISABLE_SSL is
  # set, to try it on a laptop with no proxy in front.
  def self.ssl? = !%w[1 true yes].include?(ENV["DISABLE_SSL"].to_s.strip.downcase)

  # Whether the server sends email (SMTP_ADDRESS), and whether it clones with
  # a GitHub token of its own (GH_TOKEN).
  def self.mail? = ENV["SMTP_ADDRESS"].present?

  def self.github_token? = ENV["GH_TOKEN"].present?

  # The secret key kept on the storage volume when SECRET_KEY_BASE is unset:
  # made on the first start, and read by every process after, the server's
  # and a command run beside it alike. Made and read under one lock, so a
  # process starting beside another reads the finished key, and an empty file
  # left by a start that died before writing is written then.
  def self.stored_secret_key_base(path = File.expand_path("../storage/secret_key_base", __dir__))
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, File::RDWR | File::CREAT, 0o600) do |file|
      file.flock(File::LOCK_EX)
      key = file.read.strip
      if key.empty?
        key = SecureRandom.hex(64)
        file.rewind
        file.write(key)
        file.flush
        file.truncate(file.pos)
      end
      key
    end
  end

  class Application < Rails::Application
    config.load_defaults 8.1
    config.root = File.expand_path("..", __dir__)

    config.eager_load = ENV["CI"].present?
    config.active_record.schema_format = :ruby
    # The library core's tables come from the engine's migrations, run with
    # this host's own (identity).
    # Nothing is copied.
    config.paths["db/migrate"] << FactorinLibrary::Engine.root.join("db/migrate").to_s
    # A sign-in posts a password: logged requests show it filtered.
    config.filter_parameters += %i[passw email secret token _key crypt salt certificate otp ssn cvv cvc]
    config.active_job.queue_adapter = :test if Rails.env.test?

    # An invitation's email links back to this server, by the name it is
    # reached at, and goes out through SMTP_ADDRESS (with SMTP_PORT,
    # SMTP_USERNAME and SMTP_PASSWORD) where one is set. With none, nothing
    # is sent, and an admin hands the invitation over with Copy link on
    # People. The tests keep what would be sent (config/environments/test.rb).
    # FACTORIN_MAIL_FROM is who it is from (FactorinLibrary.config.mail_from).
    host = ENV["LIBRARY_SERVER_HOST"].presence
    protocol = LibraryServer.ssl? ? "https" : "http"
    config.action_mailer.default_url_options = host ? {host: host, protocol: protocol} : {host: "localhost", port: 3000}
    if LibraryServer.mail?
      config.action_mailer.delivery_method = :smtp
      config.action_mailer.smtp_settings = {
        address: ENV["SMTP_ADDRESS"],
        port: ENV.fetch("SMTP_PORT", "587").to_i,
        user_name: ENV["SMTP_USERNAME"].presence,
        password: ENV["SMTP_PASSWORD"].presence,
        authentication: (:plain if ENV["SMTP_USERNAME"].present?),
        enable_starttls_auto: true
      }.compact
    else
      config.action_mailer.perform_deliveries = false
    end

    # The grants an access token carries: reading and writing the library
    # over MCP.
    config.api_token_scopes = {
      "content" => %w[read write]
    }
  end
end
