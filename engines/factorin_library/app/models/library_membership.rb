# One person's membership of one library, and their role in it (LibraryRole).
#
# The one implementation, shared by every host. `source` says why the row
# exists when something other than an invitation wrote it: the core leaves it
# blank, and a host names its own reasons.
#
# A host adds to it through the :library_membership load hook.
class LibraryMembership < ApplicationRecord
  self.implicit_order_column = "created_at"

  belongs_to :library
  belongs_to :user
  # The roles this member holds on single folders, above their library role
  # (LibraryGrant, EffectiveRole).
  has_many :library_grants, dependent: :destroy

  validates :user_id, uniqueness: {scope: :library_id, message: :already_a_member}
  # Somebody must be left to manage the library and its people, whether an
  # admin changes rung or leaves. Deleting the library or the person takes
  # their memberships with it, and asks nothing.
  validate :keeps_an_admin, on: :update, if: -> { will_save_change_to_role? && role_in_database == LibraryRole::ADMIN }
  before_destroy :keeps_an_admin_on_removal, if: -> { role_in_database == LibraryRole::ADMIN && !destroyed_by_association }

  include LibraryRoleColumn

  scope :admin, -> { where(role: LibraryRole::ADMIN) }

  # A custom member reaches the folders they are granted and nothing else.
  def custom? = role == LibraryRole::CUSTOM

  # Admin is the rung that manages the library (LibraryRole#manages?).
  def admin? = !!library_role&.manages?

  # What the members page names: the rung.
  def active_roles = [role.to_sym]

  # Host additions: see the class comment.
  ActiveSupport.run_load_hooks(:library_membership, self)

  private

  def keeps_an_admin
    errors.add(:role, :last_admin) unless another_admin?
  end

  def keeps_an_admin_on_removal
    return if another_admin?

    errors.add(:base, :last_admin)
    throw :abort
  end

  # Asked inside the save's transaction with the library's row locked, so two
  # admins stepping down at once are answered one after the other and the
  # second sees the first gone.
  def another_admin?
    Library.lock.find(library_id)
    LibraryMembership.admin.where(library_id: library_id).where.not(id: id).exists?
  end
end
