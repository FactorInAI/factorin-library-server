require "test_helper"

# This host's own credential: what a bearer secret resolves to, and what it
# grants.
class AccessTokenTest < ActiveSupport::TestCase
  def login = create_login!(email: "token-#{SecureRandom.hex(4)}@example.com")

  def authenticate(user, scopes) = AccessToken.authenticate(AccessToken.issue!(user: user, scopes: scopes).last)

  test "a secret resolves to its token and its owner" do
    user = login
    token = authenticate(user, %w[content:read])
    assert_equal user, token.user
  end

  test "each grant is independent" do
    write_only = authenticate(login, %w[content:write])
    assert write_only.can?("content:write")
    refute write_only.can?("content:read")
    refute write_only.can?("content:delete")

    read_only = authenticate(login, %w[content:read])
    assert read_only.can?("content:read")
    refute read_only.can?("content:write")
  end

  test "a scope this host does not configure is never granted" do
    refute authenticate(login, %w[runs:write]).can?("runs:write")
  end

  test "an unknown secret is no identity" do
    assert_nil AccessToken.authenticate("not-a-secret-this-host-issued")
    assert_nil AccessToken.authenticate("")
  end

  test "a token lasts its lifetime and no longer" do
    user = login
    _token, secret = AccessToken.issue!(user: user, scopes: %w[content:read], lifetime: 1.day)
    assert AccessToken.authenticate(secret)

    travel 2.days do
      assert_nil AccessToken.authenticate(secret)
    end
  end

  test "a token issued with no lifetime given lasts the default" do
    token, _secret = AccessToken.issue!(user: login, scopes: %w[content:read])
    assert_in_delta AccessToken::DEFAULT_LIFETIME.from_now, token.expires_at, 5.seconds
  end

  test "a revoked token is no identity" do
    token, secret = AccessToken.issue!(user: login, scopes: %w[content:read])
    token.revoke!
    assert_nil AccessToken.authenticate(secret)
  end

  test "a token from before expiry keeps working until it is revoked" do
    token, secret = AccessToken.issue!(user: login, scopes: %w[content:read])
    token.update_columns(expires_at: nil)
    assert AccessToken.authenticate(secret)

    token.revoke!
    assert_nil AccessToken.authenticate(secret)
  end
end
