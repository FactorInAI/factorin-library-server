# Signing up, which only an invitation opens (LibraryInvitation): the link's
# page (the engine's InvitationsController#show) offers it to a visitor, with
# the invitation's token. The login takes the invitation's email, so the
# invitation, which reached that address, is its proof. It signs in at once
# and goes back to the invitation, which it then accepts.
#
# An email that already has a login here signs in instead: an invitation does
# not set a password on a login somebody already has.
class RegistrationsController < FactorinLibrary::ApplicationController
  allow_unauthenticated_access
  # Each attempt costs a password hash, so a client gets ten every few minutes.
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to login_path, alert: t("sessions.create.throttled") }

  before_action :set_invitation

  # GET /signup?invitation=TOKEN
  def new
    @user = User.new(name: @invitation.name, email: @invitation.email)
  end

  # POST /signup
  def create
    @user = User.new(params.expect(user: [:name, :password, :password_confirmation]))
    @user.email = @invitation.email

    if @user.save
      start_new_session_for(@user)
      redirect_to invitation_path(@invitation)
    else
      render :new, status: :unprocessable_content
    end
  end

  private

  # A pending invitation, and an email with no login yet. Anything else signs
  # in: with no invitation there is no sign-up, and an email that has a login
  # uses it.
  def set_invitation
    return redirect_to(invitation_path(params[:invitation])) if authenticated? && params[:invitation].present?

    @invitation = LibraryInvitation.pending.find_by(token: params[:invitation].to_s)
    return redirect_to(login_path, alert: t("registrations.new.invitation_required")) unless @invitation

    return unless User.exists?(email: @invitation.email)

    # Signing in comes back to the invitation, to accept it.
    session[:return_to_after_authenticating] = invitation_url(@invitation)
    redirect_to login_path(email: @invitation.email), alert: t("registrations.new.login_exists")
  end
end
