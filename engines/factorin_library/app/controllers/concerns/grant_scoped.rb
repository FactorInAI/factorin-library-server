# frozen_string_literal: true

# The actions that answer for one record, and so for a member's role on it.
#
# Every library page needs a membership. Most of them are about the library
# as a whole (its people, its settings, whatever a host adds to it) and
# need a library-wide role: a custom member, whose role reaches nothing
# library-wide, is told there is nothing there (LibraryContext). The content
# pages are the exception, because each asks ContentAccess about the record
# in front of it, and ContentAccess asks the member's effective role on that
# record (EffectiveRole): their library role, raised by a grant on its folder.
# A controller says which of its actions those are, after the before_action
# that loads its record:
#
#   before_action :set_note, only: [...]
#   grant_scoped_reads :show, :download, :read, :index
#   grant_scoped_writes :new, :create, :upload, :edit, :update, :destroy, :move
#
# The declaration is the audit list and the gate at once, and it fails
# closed: an action nobody declared is a library-wide role's.
#
# A read is authorized in the action, by ContentAccess (ContentAccessControl
# #set_content_access) or a ReachableLibraries scope. A write is authorized by
# the service that makes it (RoleGuard, asked of the record), and here first,
# for anyone whose library role does not already write, so a form is never
# drawn for a place its viewer cannot write:
#
#   the record the action loaded   → #editable?  (#grant_write_target,
#                                    #grant_write_allowed?)
#   an action that loaded none     → #accepts_children? on the destination
#
# Every refusal is the 404 a stranger gets: nobody learns what lies outside
# what they reach.
module GrantScoped
  extend ActiveSupport::Concern

  included do
    class_attribute :grant_scoped_actions, default: [].freeze, instance_writer: false
  end

  class_methods do
    def grant_scoped_reads(*actions)
      self.grant_scoped_actions = (grant_scoped_actions + actions.map(&:to_s)).uniq.freeze
    end

    def grant_scoped_writes(*actions)
      grant_scoped_reads(*actions)
      before_action :authorize_granted_write, only: actions
    end
  end

  private

  def grant_scoped_action? = self.class.grant_scoped_actions.include?(action_name)

  def authorize_granted_write
    return if performed?
    return render_not_found unless current_library && current_membership
    return if current_membership.library_role&.permits?(:edit)

    target = grant_write_target
    allowed = if target
      grant_write_allowed?(ContentAccess.for(current_user, target))
    else
      folder = current_library.folders.active.find_by(id: grant_destination_folder_id)
      folder.present? && ContentAccess.for(current_user, folder).accepts_children?
    end
    render_not_found unless allowed
  end

  # The record the action loaded. A controller whose record is not named for
  # it — a skill's files are written through the skill — overrides this.
  def grant_write_target = instance_variable_get("@#{controller_name.singularize}")

  # What a write to the loaded record asks of the member's access to it. A
  # controller with a write a mirror does not close (a skill's local metadata)
  # overrides this for those actions.
  def grant_write_allowed?(access) = access.editable?

  # Flat from the upload forms and the New menu, nested from a create form.
  def grant_destination_folder_id
    params[:folder_id].presence || params.dig(controller_name.singularize, :folder_id).presence
  end
end
