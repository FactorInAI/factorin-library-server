# What the library core needs of a host's login, and nothing more: its
# memberships and the libraries they reach. ReachableLibraries, ContentAccess
# and LibraryRole read a user through these two associations and its #id.
#
# Every host's User includes it, directly or through a concern of its own.
module LibraryMember
  extend ActiveSupport::Concern

  included do
    has_many :library_memberships, dependent: :destroy
    has_many :libraries, through: :library_memberships
  end
end
