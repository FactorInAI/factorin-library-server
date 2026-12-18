ENV["RAILS_ENV"] ||= "test"

# Before the app loads, so nothing it loads can open a connection out.
require_relative "support/no_outbound"

# Attachments on disk under tmp/ unless the run names a store
# (FACTORIN_STORAGE=s3 against the S3 test store in CI), so a test run never writes into
# the storage a development server keeps.
ENV["FACTORIN_STORAGE_ROOT"] ||= File.expand_path("../tmp/storage/attachments", __dir__)

require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"
require "factorin_library/test_builders"

module FactorinLibrary
  # This host's half of the engine's tests (FactorinLibrary::TestBuilders
  # lists what a host supplies), on its own identity and database.
  module TestHost
    def create_login!(email:) = User.create!(email: email, password: SecureRandom.base58(24))

    def create_library!(name:, owner:) = Library.create!(name: name, creator: owner)

    # Well formed, and naming nothing here: this host has no integrations.
    def integration_reference = {"catalog" => "https://example.com/integrations/mail"}

    # A bearer secret for `user` granting `scopes`: one of this server's
    # access tokens.
    def issue_secret!(user:, scopes:) = AccessToken.issue!(user: user, scopes: scopes).last

    # Where this host serves MCP to a token issue_secret! makes: its host
    # (nil for the test default) and its path.
    def mcp_endpoint = {host: nil, path: "/mcp"}

    # The session a page reads: the login signs in through the sign-in page,
    # with a password set for it here.
    def sign_in(user)
      password = SecureRandom.hex(16)
      user.update!(password: password)
      post session_path, params: {email: user.email, password: password}
    end
  end
end

class ActiveSupport::TestCase
  include FactorinLibrary::TestHost, FactorinLibrary::TestBuilders
end

# A run on an S3-compatible store (FACTORIN_STORAGE=s3, the S3 test store in CI) makes its
# bucket first, as an operator would before starting the server.
if FactorinLibrary.storage.is_a?(FactorinLibrary::Storage::S3)
  begin
    FactorinLibrary.storage.client.create_bucket(bucket: FactorinLibrary.storage.bucket)
  rescue Aws::S3::Errors::BucketAlreadyOwnedByYou, Aws::S3::Errors::BucketAlreadyExists
    # Made by an earlier run.
  end
end
