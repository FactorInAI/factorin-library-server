# frozen_string_literal: true

# A member's role on one folder or item: their library role, raised by every
# LibraryGrant on the record's folder or a folder above it.
#
# A grant is a role on one folder, held by a member, and it only ever raises:
# the effective role is the highest of the library role and the grants on the
# way up, so a Viewer with an Editor grant writes inside that folder, and a
# Member with a Viewer grant somewhere loses nothing. A custom member has a
# library role that reaches nothing, so their grants are all they reach.
#
# What has no folder (an item at the library root, a host's own record) has
# nothing a grant could sit on, and answers with the library role alone.
#
# The answer is a LibraryRole, which is what ContentAccess, RoleGuard and the
# trees ask: the ladder and ContentAccess.effect_of hold for it as for any
# rung. Nil for somebody who is not a member.
#
# A member's grants are loaded once per request (Grants, reset with every
# request and job like any CurrentAttributes, and whenever a grant is
# written). The library role is read each time it is asked for
# (LibraryRole.for).
#
# A plain domain object beside LibraryRole: it answers questions and changes
# nothing.
class EffectiveRole
  # The request's memo of grants, per member per library.
  class Grants < ActiveSupport::CurrentAttributes
    attribute :loaded

    def self.fetch(user_id, library_id)
      self.loaded ||= {}
      loaded[[user_id, library_id]] ||= yield
    end
  end

  def self.for(user, library) = new(user, library)

  # A member's role on a record, nil for anyone who is not a member.
  def self.on(user, record)
    library = record.library if record.respond_to?(:library)
    self.for(user, library).on(record)
  end

  # Forgets every loaded grant. LibraryGrant calls it whenever one is written,
  # so an answer never outlives the row it was read from.
  def self.reset = Grants.reset

  def initialize(user, library)
    @user = user
    @library = library
  end

  attr_reader :user, :library

  # The member's rung in the library as a whole, nil when they are not one.
  def library_role
    return @library_role if defined?(@library_role)
    @library_role = library.is_a?(Library) ? LibraryRole.for(user, library) : nil
  end

  def member? = !library_role.nil?

  # Whether the member reaches the whole library: any rung but custom.
  def whole? = !!library_role&.whole?

  # The member's grants in this library, as folder id => LibraryRole.
  def grants
    return {} unless member?

    @grants ||= Grants.fetch(user.id, library.id) do
      LibraryGrant.joins(:library_membership)
        .where(library_id: library.id, library_memberships: {user_id: user.id})
        .pluck(:folder_id, :role).to_h
    end.transform_values { LibraryRole.new(it) }
  end

  # The role an action on a record is asked of: for one that changes a folder
  # itself (ContentAccess::ON_ITSELF), the role on the folder holding it, or
  # the library role at the root; for anything else, the role on the record.
  # So a grant on a folder opens everything in it and not the folder's own
  # name, place or existence, which belong to its parent.
  def for_action(record, action)
    folder = record.is_a?(Skill) ? record.folder : record
    return on(record) unless folder.is_a?(Folder) && ContentAccess::ON_ITSELF.include?(action.to_sym)

    on(folder.parent)
  end

  # The role on a folder, an item, or the facade over either; the library
  # role for anything that sits in no folder.
  def on(record)
    return nil unless member?
    return library_role if grants.empty?

    folder = folder_of(record)
    return library_role unless folder

    LibraryRole.max(library_role, *grants.values_at(*folder.self_and_ancestors.map(&:id)))
  end

  # The granted folders whose role reaches `action` (a key of
  # ContentAccess.action_effects): the roots of what the grants open to it.
  def granted_folder_ids(action = :view)
    grants.select { |_id, role| role.permits?(action) }.keys
  end

  private

  # The folder a record is or sits in. A Prompt or Note wraps a ContentItem, a
  # Skill wraps a Folder.
  def folder_of(record)
    record = record.content_item if record.is_a?(ContentItemFacade)
    record = record.folder if record.is_a?(Skill)
    return record if record.is_a?(Folder)

    record.folder if record.respond_to?(:folder)
  end
end
