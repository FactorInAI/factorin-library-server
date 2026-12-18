# frozen_string_literal: true

require "test_helper"

# Icons are printed only where a host serves them: a host name alone is not
# a promise that the icon files are there.
class Mcp::ServerBrandingTest < ActiveSupport::TestCase
  setup do
    @app_host = FactorinLibrary.config.app_host
    @icon_host = FactorinLibrary.config.icon_host
    @source = [FactorinLibrary.config.source_url, FactorinLibrary.config.source_revision]
    @website_url = FactorinLibrary.config.instance_variable_get(:@mcp_website_url)
  end

  teardown do
    FactorinLibrary.config.app_host = @app_host
    FactorinLibrary.config.icon_host = @icon_host
    FactorinLibrary.config.source_url, FactorinLibrary.config.source_revision = @source
    FactorinLibrary.config.mcp_website_url = @website_url
  end

  # AGPL section 13: the source at the commit running, which the build names.
  test "the source link names the running commit, or the repository without one" do
    FactorinLibrary.config.source_url = "https://github.com/example/fork.git"
    FactorinLibrary.config.source_revision = "0123abc"
    assert_equal "https://github.com/example/fork/tree/0123abc", FactorinLibrary.source_link

    FactorinLibrary.config.source_revision = nil
    assert_equal "https://github.com/example/fork", FactorinLibrary.source_link

    FactorinLibrary.config.source_revision = "not a ref\"><script>"
    assert_equal "https://github.com/example/fork", FactorinLibrary.source_link
  end

  test "the websiteUrl is the source link unless the host names a site" do
    FactorinLibrary.config.source_url = "https://github.com/example/fork"
    FactorinLibrary.config.source_revision = "v1.2.0"
    FactorinLibrary.config.mcp_website_url = nil
    assert_equal "https://github.com/example/fork/tree/v1.2.0", Mcp::ServerBranding.server_info[:website_url]

    FactorinLibrary.config.mcp_website_url = "https://example.com"
    assert_equal "https://example.com", Mcp::ServerBranding.server_info[:website_url]
  end

  test "a host with a name but no icons advertises none" do
    FactorinLibrary.config.app_host = "library.example.test"
    FactorinLibrary.config.icon_host = nil

    assert_nil Mcp::ServerBranding.icons
    assert_not Mcp::ServerBranding.server_info.key?(:icons)
  end

  test "icons point at the host that serves them" do
    FactorinLibrary.config.icon_host = "icons.example.test"

    srcs = Mcp::ServerBranding.icons.map(&:src)
    assert_equal %w[icon.svg web-app-manifest-192x192.png web-app-manifest-512x512.png].map { "https://icons.example.test/#{it}" }, srcs
  end
end
