# What the Server page (ServersController) shows: each part of the server's
# configuration, read from where it is set, with the variable that sets it.
class ServerSettings
  Setting = Data.define(:key, :value, :variable)

  def initialize(request:)
    @request = request
  end

  def all
    [
      Setting.new(:host, host, "LIBRARY_SERVER_HOST"),
      Setting.new(:mcp, mcp_url, "LIBRARY_SERVER_HOST"),
      Setting.new(:ssl, ssl, "DISABLE_SSL"),
      Setting.new(:mail, mail, "SMTP_ADDRESS"),
      Setting.new(:mail_from, FactorinLibrary.config.mail_from, "FACTORIN_MAIL_FROM"),
      Setting.new(:storage, storage, "FACTORIN_STORAGE"),
      Setting.new(:github, github, "GH_TOKEN"),
      Setting.new(:cloud_ads, cloud_ads, "HIDE_FACTORIN_CLOUD_ADS"),
      Setting.new(:source, FactorinLibrary.source_link.to_s, "FACTORIN_SOURCE_REVISION")
    ]
  end

  private

  attr_reader :request

  def host = ENV["LIBRARY_SERVER_HOST"].presence || request.host

  def mcp_url = Rails.application.routes.url_helpers.mcp_url(host: request.host, port: request.optional_port, protocol: request.protocol)

  def ssl = Rails.application.config.force_ssl ? "HTTPS" : "HTTP"

  def mail = ENV["SMTP_ADDRESS"].presence || I18n.t("servers.show.values.mail_off")

  def storage
    storage = FactorinLibrary.storage
    storage.is_a?(FactorinLibrary::Storage::S3) ? "S3: #{storage.bucket}" : I18n.t("servers.show.values.disk")
  end

  def github = I18n.t(LibraryServer.github_token? ? "servers.show.values.github_on" : "servers.show.values.github_off")

  def cloud_ads = I18n.t(CloudAds.shown? ? "servers.show.values.shown" : "servers.show.values.hidden")
end
