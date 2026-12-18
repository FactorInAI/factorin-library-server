# frozen_string_literal: true

# An invitation to join a library: whom it asks (a name and an email), who
# asked, the role they will join with (LibraryRole), and the folders they will
# hold a role on once they accept (`folder_grants`, a list of {folder_id,
# role}, the rows LibraryGrantEditor.rows reads). The role custom, which
# reaches nothing library-wide, with folders is how somebody is invited to
# part of a library and nothing else.
#
# The token is the invitation's address and the whole of its secret: whoever
# opens the link and is signed in may accept it, so a new email gets a new
# token and the link sent to the old one opens nothing. Accepting makes the
# membership and a LibraryGrant for each folder still in the library, in one
# transaction, and deletes the invitation. One that is never accepted lapses
# EXPIRES_IN after it was last sent or edited, and stays until it is canceled;
# sending it again revives it.
#
# A host adds to it through the :library_invitation load hook.
class LibraryInvitation < ApplicationRecord
  self.implicit_order_column = "created_at"

  # How long a link stays good after the invitation was last sent or changed.
  EXPIRES_IN = 7.days

  belongs_to :library

  has_secure_token :token

  include LibraryRoleColumn

  normalizes :email, with: ->(email) { email.strip.downcase }

  before_update -> { self.token = self.class.generate_unique_secure_token }, if: :will_save_change_to_email?

  validates :name, presence: true
  validates :email, presence: true, format: {with: URI::MailTo::EMAIL_REGEXP, allow_blank: true}
  validates :email, uniqueness: {scope: :library_id, message: :invited}
  validate :not_a_member_yet, on: :create
  validate :folder_grants_are_this_librarys

  scope :pending, -> { where(updated_at: EXPIRES_IN.ago..) }

  def to_param = token

  # Who sent it, while they still have a login: nil afterwards. A login is the
  # host's User, which the core asks for by its id rather than naming it in
  # an association.
  def invited_by
    return unless invited_by_id

    @invited_by = User.find_by(id: invited_by_id) unless @invited_by&.id == invited_by_id
    @invited_by
  end

  def invited_by=(user)
    @invited_by = user
    self.invited_by_id = user&.id
  end

  def expired? = updated_at < EXPIRES_IN.ago

  # The folders it grants, as a form posts and draws them.
  def grants = folder_grants

  def grants=(posted)
    self.folder_grants = LibraryGrantEditor.rows(posted)
  end

  # The folders it names that are still in the library, in path order.
  def granted_folders
    return Folder.none unless library

    library.folders.active.where(id: folder_grants.map { it["folder_id"] }).order(:path)
  end

  # Mails the link, on a host that sends email (FactorinLibrary.config
  # .sends_mail), and starts the invitation's time again.
  def deliver
    touch
    LibraryInvitationMailer.with(invitation: self).invitation.deliver_later if FactorinLibrary.config.sends_mail?
  end

  # Saves it and mails the link. False, with its errors, when it does not
  # save.
  def save_and_deliver
    saved = save
    deliver if saved
    saved
  end

  # Joins `user` to the library, with the invited role and a grant on each
  # folder named that is still there, and deletes the invitation. Somebody
  # who is already a member keeps the higher of their role and the invited
  # one, and a grant they already hold is kept at the higher of the two: an
  # invitation only ever adds. Answers the membership.
  def accept!(user)
    transaction do
      membership = library.library_memberships.find_or_initialize_by(user: user)
      membership.role = membership.new_record? ? role : LibraryRole.max(membership.library_role, library_role).name
      membership.save!
      folder_grants.each { grant_folder!(membership, it) }
      destroy!
      membership
    end
  end

  private

  def grant_folder!(membership, entry)
    folder = library.folders.active.find_by(id: entry["folder_id"])
    return unless folder

    grant = membership.library_grants.find_or_initialize_by(folder: folder)
    grant.library = library
    grant.role = LibraryRole.max(grant.library_role, LibraryRole.new(entry["role"])).name
    grant.save!
  end

  def not_a_member_yet
    return if library.nil? || email.blank?

    errors.add(:email, :already_a_member) if library.users.where(email: email).exists?
  end

  def folder_grants_are_this_librarys
    return if folder_grants.blank?
    return errors.add(:base, :folder_invalid) unless library

    ids = folder_grants.map { it["folder_id"] }
    errors.add(:base, :folder_invalid) unless library.folders.active.where(id: ids).count == ids.uniq.size
    errors.add(:base, :folder_role_invalid) unless folder_grants.all? { LibraryRole::GRANTABLE.include?(it["role"]) }
  end

  ActiveSupport.run_load_hooks(:library_invitation, self)
end
