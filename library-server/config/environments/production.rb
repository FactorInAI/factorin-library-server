# A deployed server (Dockerfile): behind a proxy that ends TLS, logging to
# stdout, with SECRET_KEY_BASE and DATABASE_URL from the environment.
Rails.application.configure do
  config.enable_reloading = false
  config.eager_load = true
  config.consider_all_requests_local = false

  # The proxy ends TLS and forwards plain HTTP, so every request is taken as
  # HTTPS, and cookies and redirects say so. The health check is left alone:
  # the proxy asks it over plain HTTP. DISABLE_SSL serves plain HTTP with no
  # proxy, to try the server on a laptop (http://localhost:3000).
  config.assume_ssl = LibraryServer.ssl?
  config.force_ssl = LibraryServer.ssl?
  config.ssl_options = {redirect: {exclude: ->(request) { request.path == "/up" }}}

  # SECRET_KEY_BASE signs sessions and upload links. Without it, the server
  # makes one on its first start and keeps it on the storage volume. The image's
  # build precompiles with a dummy, and keeps none.
  config.secret_key_base = ENV["SECRET_KEY_BASE"].presence || LibraryServer.stored_secret_key_base unless ENV["SECRET_KEY_BASE_DUMMY"]

  config.log_tags = [:request_id]
  config.logger = ActiveSupport::TaggedLogging.logger($stdout)
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")
  config.silence_healthcheck_path = "/up"
  config.active_support.report_deprecations = false

  # Jobs are rows in this server's own database (Solid Queue), so a restart
  # or a deploy loses none. config/puma.rb runs them inside the web server.
  config.active_job.queue_adapter = :solid_queue

  config.active_record.dump_schema_after_migration = false
  config.active_record.attributes_for_inspect = [:id]

  # Only the name this server is reached at, where one is set; the health
  # check answers whatever name the proxy asks it by.
  if (host = ENV["LIBRARY_SERVER_HOST"].presence)
    config.hosts << host
    config.host_authorization = {exclude: ->(request) { request.path == "/up" }}
  end
end
