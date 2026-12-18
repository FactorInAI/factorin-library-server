# frozen_string_literal: true

# A library's people (/libraries/:library_slug/members): its memberships,
# each with its role (LibraryRole) and the folders it holds a role on
# (LibraryGrant), and the invitations still pending.
#
# Every member whose role reaches the whole library sees the list; a custom
# member, who reaches only their folders, is not shown who else is here
# (LibraryContext refuses them the page). Changing a member is an admin's:
# their role and their folders, saved together in one transaction so a
# refused row saves neither (LibraryGrantEditor), or removing them. Nobody
# removes themselves.
#
# A host acts through two named calls, doing nothing here, and through the
# :members_controller load hook that defines them:
#
#   member_locked?(membership)      whether the membership's role is not
#                                   for an admin to change or remove
#   after_member_saved(membership)  what the host keeps beside a membership,
#                                   saved after it from the same form
#
# What the pages draw, a host adds to through Members::ListComponent and
# Members::FormComponent.
class MembersController < FactorinLibrary::ApplicationController
  # The named calls a host answers, doing nothing by default. In a module of
  # their own, so a host's module included after it wins.
  module HostCalls
    private

    def member_locked?(_membership) = false

    def after_member_saved(_membership) = nil
  end

  include HostCalls
  include PostedGrants

  helper_method :member_locked?

  before_action :ensure_can_administer, except: :index
  before_action :set_membership, except: :index
  # Removing somebody takes access away and writes nothing, so a library
  # closed to writes still lets an admin do it.
  skip_read_only_guard! only: :destroy

  # GET /libraries/:library_slug/members
  def index
    @memberships = current_library.library_memberships.includes(:user).order(:created_at)
    @invitations = LibraryInvitation.where(library: current_library).order(:created_at)
    @admin = current_membership.admin?
    # Switch, where "/" opens another library than this one.
    @switchable = library_cookie_id.to_s != current_library.id.to_s
  end

  # GET /libraries/:library_slug/members/:id/edit
  def edit
    @grant_editor = LibraryGrantEditor.new(membership: @membership)
  end

  # PATCH /libraries/:library_slug/members/:id
  def update
    role = params.dig(:membership, :role)
    @membership.role = role if role.present? && !member_locked?(@membership)
    @grant_editor = LibraryGrantEditor.new(membership: @membership)
    @grants = posted_grants(:membership)
    @grant_editor.grants = @grants if @grants

    if save_member
      after_member_saved(@membership)
      redirect_to library_members_path(current_library.slug), notice: t("factorin_library.members.updated")
    else
      render :edit, status: :unprocessable_content
    end
  end

  # DELETE /libraries/:library_slug/members/:id
  def destroy
    if @membership.user_id == current_user.id || member_locked?(@membership)
      return redirect_to(library_members_path(current_library.slug), alert: t("factorin_library.members.refused"), status: :see_other)
    end

    if @membership.destroy
      redirect_to library_members_path(current_library.slug), notice: t("factorin_library.members.removed"), status: :see_other
    else
      message = @membership.errors.full_messages.first || t("factorin_library.members.refused")
      redirect_to library_members_path(current_library.slug), alert: message, status: :see_other
    end
  end

  private

  def set_membership
    @membership = current_library.library_memberships.includes(:user).find_by(id: params[:id])
    render_not_found unless @membership
  end

  # The role and the folders together, or neither. The editor's errors are
  # the form's, drawn above it with the membership's.
  def save_member
    LibraryMembership.transaction do
      saved = @membership.save && (@grants.nil? || @grant_editor.save)
      @grant_editor.errors.each { |error| @membership.errors.add(:base, error.message) }
      raise ActiveRecord::Rollback unless saved

      true
    end
  end

  ActiveSupport.run_load_hooks(:members_controller, self)
end
