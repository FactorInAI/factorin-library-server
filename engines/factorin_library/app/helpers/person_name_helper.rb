# frozen_string_literal: true

# What a page, an email or a refusal calls a person: their name, where the
# host's User has one, else their email. Asked as a helper, or of the module
# itself where there is no view (VersionGuard, a tool).
module PersonNameHelper
  def self.of(user) = user.try(:name).presence || user.email

  def person_name(user) = PersonNameHelper.of(user)
end
