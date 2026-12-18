# A login: an email and a password, the sessions it signs in with and the
# access tokens an AI app connects with. The library core reads it as a
# LibraryMember. The first login made on a server is its admin.
class User < ApplicationRecord
  include LibraryMember

  PASSWORD_MIN_LENGTH = 8

  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :access_tokens, dependent: :destroy

  normalizes :email, with: ->(email) { email.strip.downcase }
  validates :email, presence: true, uniqueness: {case_sensitive: false}
  validates :password, length: {minimum: PASSWORD_MIN_LENGTH}, allow_nil: true

  before_create { self.admin = true unless User.exists? }
end
