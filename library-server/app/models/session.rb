# A signed-in browser: the row a signed cookie names (Authentication).
class Session < ApplicationRecord
  belongs_to :user
end
