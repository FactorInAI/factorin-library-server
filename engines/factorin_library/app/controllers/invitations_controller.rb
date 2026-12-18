# frozen_string_literal: true

# Inviting people to a library, and an invitation's own page.
#
# An admin invites under /libraries/:library_slug/invitations: a name, an
# email, the role they will join with (Member unless chosen otherwise) and
# the folders they will hold a role on (LibraryInvitation). From the People
# page an admin sends one again, copies its link, edits it or cancels it.
#
# The link (/invitations/:token) opens the invitation for whoever holds it.
# Somebody signed in accepts it or declines it; anybody else signs in first
# (#sign_in, which asks the host for a session and comes back) or, where the
# host routes `signup`, makes a login with the invitation's token, after
# which the host brings them back here. Accepting joins them to the library
# and lands them in it.
#
# A host acts through one named call, doing nothing here, defined by the
# :invitations_controller load hook:
#
#   refuse_invitation?(invitation)  why the library may not invite this
#                                   person, or take them in, as a sentence,
#                                   or nil: asked when it is sent and when
#                                   it is accepted
class InvitationsController < FactorinLibrary::ApplicationController
  # The named call a host answers, doing nothing by default. In a module of
  # their own, so a host's module included after it wins.
  module HostCalls
    private

    def refuse_invitation?(_invitation) = nil
  end

  include HostCalls
  include PostedGrants

  # The admin's actions, on the library in the URL.
  ADMIN_ACTIONS = %i[new create edit update destroy resend].freeze
  # The invitation's own page and what is done there, by whoever holds its
  # link, about no library in the URL.
  LINK_ACTIONS = %i[show decline sign_in accept].freeze

  allow_unauthenticated_access only: :show
  # Taking an invitation changes nothing in the library a person is in, and
  # canceling one writes nothing, so neither waits on a library being open
  # to writes.
  skip_read_only_guard! only: [*LINK_ACTIONS, :destroy]

  before_action :ensure_can_administer, only: ADMIN_ACTIONS
  before_action :set_invitation, only: %i[edit update destroy resend]
  before_action :set_linked_invitation, only: LINK_ACTIONS

  # GET /libraries/:library_slug/invitations/new
  def new
    @invitation = LibraryInvitation.new(library: current_library,
      role: params[:role].presence_in(LibraryRole::ROLES) || LibraryRole::DEFAULT)
    @invitation.grants = [{folder_id: params[:folder_id]}] if params[:folder_id].present?
  end

  # POST /libraries/:library_slug/invitations
  def create
    @invitation = LibraryInvitation.new(invitation_params.merge(library: current_library, invited_by: current_user))

    if (refusal = refuse_invitation?(@invitation))
      @invitation.errors.add(:base, refusal)
      render :new, status: :unprocessable_content
    elsif @invitation.save_and_deliver
      redirect_to library_members_path(current_library.slug), notice: sent_notice
    else
      render :new, status: :unprocessable_content
    end
  end

  # GET /libraries/:library_slug/invitations/:id/edit
  def edit
  end

  # PATCH /libraries/:library_slug/invitations/:id
  def update
    if @invitation.update(invitation_params)
      redirect_to library_members_path(current_library.slug), notice: t("factorin_library.invitations.updated")
    else
      render :edit, status: :unprocessable_content
    end
  end

  # DELETE /libraries/:library_slug/invitations/:id
  def destroy
    @invitation.destroy
    redirect_to library_members_path(current_library.slug), status: :see_other,
      notice: t("factorin_library.invitations.canceled")
  end

  # POST /libraries/:library_slug/invitations/:id/resend
  def resend
    @invitation.deliver
    redirect_to library_members_path(current_library.slug), status: :see_other,
      notice: sent_notice
  end

  # GET /invitations/:token
  def show
  end

  # GET /invitations/:token/sign_in: asks for a session, which the host
  # gives by sending a visitor to sign in and back here, and opens the
  # invitation again.
  def sign_in
    redirect_to invitation_path(@invitation)
  end

  # POST /invitations/:token/accept
  def accept
    if (refusal = refuse_invitation?(@invitation))
      return redirect_to(invitation_path(@invitation), alert: refusal)
    end

    membership = @invitation.accept!(current_user)
    library = membership.library
    remember_library!(library)
    redirect_to library_root_path(library.slug), notice: t("factorin_library.invitations.joined", library: library.name)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to invitation_path(@invitation), alert: e.record.errors.full_messages.first
  end

  # DELETE /invitations/:token
  def decline
    @invitation.destroy
    redirect_to main_app.root_path, status: :see_other, notice: t("factorin_library.invitations.declined")
  end

  private

  def set_invitation
    @invitation = LibraryInvitation.where(library: current_library).find_by(token: params[:id])
    render_not_found unless @invitation
  end

  # Whoever holds the link reaches it, while it is pending. One that lapsed,
  # was taken or was canceled says so, and says nothing about whose it was.
  def set_linked_invitation
    @invitation = LibraryInvitation.pending.includes(:library).find_by(token: params[:token])
    return if @invitation

    redirect_to main_app.root_path, alert: t("factorin_library.invitations.missing")
  end

  # The folders with the rest, which the invitation checks before it saves.
  def invitation_params
    attributes = params.expect(invitation: [:name, :email, :role])
    grants = posted_grants(:invitation)
    grants ? attributes.merge(grants: grants) : attributes
  end

  # What the person who invited reads: it was mailed, or, on a host that
  # sends no email, its link is on People to hand over.
  def sent_notice
    key = FactorinLibrary.config.sends_mail? ? "sent" : "made"
    t("factorin_library.invitations.#{key}", email: @invitation.email)
  end

  ActiveSupport.run_load_hooks(:invitations_controller, self)
end
