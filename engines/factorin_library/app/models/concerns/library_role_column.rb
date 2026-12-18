# frozen_string_literal: true

# The `role` column on a library membership or an invitation to one: one rung
# of LibraryRole's ladder. Included by LibraryMembership itself, and by a
# host's invitation model, beside whatever flags the host keeps there.
module LibraryRoleColumn
  extend ActiveSupport::Concern

  included do
    validates :role, inclusion: {in: LibraryRole::ROLES}

    scope :with_role, ->(role) { where(role: role.to_s) }
  end

  # nil until the role is one LibraryRole knows: a form can send anything,
  # and the inclusion validation, not a crash, is what answers it.
  def library_role = (LibraryRole.new(role) if LibraryRole::ROLES.include?(role))
end
