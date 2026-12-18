require "digest"

# A bearer token this server issued to one user. Only a digest is stored: the
# secret is shown once, at issue. Its grants are this host's vocabulary
# (config.api_token_scopes), each independent: a write grant does not carry
# the read. Its person issues and revokes it on the Access tokens page
# (AccessTokensController), or an administrator from the command line
# (`library_server:token`, `library_server:revoke`); a token with no expiry
# lasts until it is revoked.
class AccessToken < ApplicationRecord
  # How long a token lasts unless its issuer says otherwise.
  DEFAULT_LIFETIME = 365.days

  belongs_to :user

  scope :live, -> { where(revoked_at: nil).where("expires_at IS NULL OR expires_at > ?", Time.current) }

  # The token a request presents, or nil for a secret this server never
  # issued, or one that has expired or been revoked.
  def self.authenticate(secret)
    return if secret.blank?

    live.find_by(token_digest: digest(secret))
  end

  # A new token for `user`, lasting `lifetime` (nil: until revoked); the
  # secret comes back once, beside the record.
  def self.issue!(user:, scopes:, lifetime: DEFAULT_LIFETIME, name: nil)
    secret = SecureRandom.base58(32)
    [create!(user: user, name: name, scopes: scopes, token_digest: digest(secret), expires_at: lifetime&.from_now), secret]
  end

  def self.digest(secret) = Digest::SHA256.hexdigest(secret)

  # Every configured "resource:action" pair. A scope that is not configured
  # is never granted, so removing one from the config revokes it.
  def self.available_scopes
    Rails.application.config.api_token_scopes.flat_map { |resource, actions| actions.map { "#{resource}:#{it}" } }
  end

  def revoke! = update!(revoked_at: Time.current)

  def live? = revoked_at.nil? && (expires_at.nil? || expires_at.future?)

  def can?(scope) = self.class.available_scopes.include?(scope) && scopes.include?(scope)

  # What a log or a counter keys this credential by (Mcp::ReadBudget): its
  # id, never its secret.
  def audit_id = id
end
