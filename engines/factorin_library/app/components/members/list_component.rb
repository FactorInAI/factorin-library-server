# frozen_string_literal: true

# A library's People page: its members, each with their role and the folders
# they hold a role on, then the invitations still pending, each with the role
# and folders it will give. An admin edits a member, invites somebody, and
# sends, copies, edits or cancels an invitation; anybody else whose role
# reaches the whole library reads it. Switch, for somebody whose "/" opens
# another library, makes this one theirs.
#
# A host adds to a member's row through two slots, filled from a module
# prepended through the :members_list_component load hook (its
# #before_render calls super and then fills them), each given the
# membership and drawing nothing where it is not filled:
#
#   member_badges   badges after the member's role
#                   (with_member_badge(membership:) { ... })
#   member_columns  a column of its own, under the header it names
#                   (with_member_column(membership:, column:) { ... }); a
#                   column no row fills is not drawn
#
# and one for the page, drawn under its description:
#
#   notice          what the host has to say about the library's people
#                   (with_notice { ... })
#
# What a filling module reads: #library, #memberships (each with its
# `user`), #viewer and #admin?.
class Members::ListComponent < FactorinLibrary::Component
  renders_many :member_badges, Members::MemberSlotComponent
  renders_many :member_columns, Members::MemberSlotComponent
  renders_one :notice

  def initialize(library:, memberships:, invitations:, viewer:, admin:, switchable: false)
    @library = library
    @memberships = memberships
    @invitations = invitations
    @viewer = viewer
    @admin = admin
    @switchable = switchable
  end

  attr_reader :library, :memberships, :invitations, :viewer

  def admin? = @admin

  def switchable? = @switchable

  # The slots are indexed once, by membership (and column), so drawing a row
  # looks its own up rather than walking every row's.
  def badges_for(membership) = badges_by_membership.fetch(membership.id, [])

  # The host's columns, in the order they were first filled.
  def columns = @columns ||= member_columns.map(&:column).uniq

  def cell_for(membership, column) = cells_by_membership_and_column[[membership.id, column]]

  # Each member's folders, by path: [[path, role]].
  def folders_for(membership)
    grants_by_membership.fetch(membership.id, []).map { [it.folder.path, it.role] }
  end

  # The folders an invitation will grant that are still in the library.
  def invited_folders_for(invitation)
    invitation.folder_grants
      .filter_map { |grant| (folder = invited_folders[grant["folder_id"]]) && [folder.path, grant["role"]] }
      .sort_by { it.first.downcase }
  end

  def you?(membership) = viewer && membership.user_id == viewer.id

  def role_label(role) = t("library_memberships.role_names.#{role}")

  private

  def badges_by_membership
    @badges_by_membership ||= member_badges.group_by { it.membership.id }
  end

  # The first cell filled for a member's column.
  def cells_by_membership_and_column
    @cells_by_membership_and_column ||= member_columns.reverse.index_by { [it.membership.id, it.column] }
  end

  def grants_by_membership
    @grants_by_membership ||= LibraryGrant.where(library: library, library_membership_id: memberships.map(&:id))
      .includes(:folder).sort_by { it.folder.path.downcase }.group_by(&:library_membership_id)
  end

  def invited_folders
    @invited_folders ||= begin
      ids = invitations.flat_map { it.folder_grants.map { |grant| grant["folder_id"] } }
      ids.any? ? library.folders.active.where(id: ids).index_by(&:id) : {}
    end
  end

  ActiveSupport.run_load_hooks(:members_list_component, self)
end
