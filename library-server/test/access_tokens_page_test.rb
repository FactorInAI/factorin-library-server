require "test_helper"

# The Access tokens page (AccessTokensController): a person issues a token
# with a name, access and lifetime, sees its secret and the MCP address once,
# and revokes it; nobody reaches another's tokens.
class AccessTokensPageTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("connector")
    sign_in @user
  end

  test "a token is issued, shown once with the MCP address, and authenticates" do
    post access_tokens_path, params: {name: "Claude", access: "write", lifetime: "30"}
    assert_response :created
    secret = css_select("#issued-secret").first["value"]
    assert_select "#mcp-url[value=?]", mcp_url

    token = AccessToken.authenticate(secret)
    assert_equal [@user, "Claude"], [token.user, token.name]
    assert token.can?("content:write")
    assert_in_delta 30.days.from_now, token.expires_at, 1.minute

    get access_tokens_path
    assert_select "#issued-secret", count: 0
    assert_select "[data-token=?]", token.id
  end

  test "a read-only token reads and does not write, and one may never expire" do
    post access_tokens_path, params: {name: "Reader", access: "read", lifetime: "never"}
    token = AccessToken.authenticate(css_select("#issued-secret").first["value"])
    assert token.can?("content:read")
    refute token.can?("content:write")
    assert_nil token.expires_at
  end

  test "a token is revoked, and another person's is not found" do
    token, secret = AccessToken.issue!(user: @user, scopes: %w[content:read])
    delete access_token_path(token)
    assert_redirected_to access_tokens_path
    assert_nil AccessToken.authenticate(secret)

    others, = AccessToken.issue!(user: create_user!("other"), scopes: %w[content:read])
    delete access_token_path(others)
    assert_response :not_found
    assert others.reload.live?
  end
end
