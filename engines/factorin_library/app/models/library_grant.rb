# A member's role on one folder of their library: this member holds this role
# on this folder and everything under it. One row per member per folder, never
# on the library root — a role on everything is the membership's own.
#
# A grant only ever raises. The member's effective role on a record is the
# higher of their library role and every grant on the record's folder or a
# folder above it (EffectiveRole), so a grant below the role they already
# hold changes nothing. A custom member, whose library role reaches nothing,
# reaches exactly what their grants name.
#
# The role is a rung of the membership ladder that reaches content: viewer,
# editor or member (LibraryRole::GRANTABLE). Managing the library is the
# membership's question and never a grant's, so there is no admin grant.
class LibraryGrant < ApplicationRecord
  belongs_to :library
  belongs_to :library_membership
  belongs_to :folder

  validates :role, inclusion: {in: LibraryRole::GRANTABLE}
  validates :library_membership_id, uniqueness: {scope: :folder_id}
  validate :membership_belongs_to_library
  validate :folder_belongs_to_library

  # A written grant changes what its member reaches at once, within the
  # request that wrote it too.
  after_save { EffectiveRole.reset }
  after_destroy { EffectiveRole.reset }

  def library_role = (LibraryRole.new(role) if LibraryRole::GRANTABLE.include?(role))

  private

  def membership_belongs_to_library
    errors.add(:library_membership, :invalid) if library_membership && library_membership.library_id != library_id
  end

  def folder_belongs_to_library
    errors.add(:folder, :invalid) if folder && folder.library_id != library_id
  end
end
