# Signing in and out: the sign-in page (`login`) and the session it starts,
# which a DELETE ends from the engine's session menu. A page of the engine's,
# so it is drawn in the engine's layout.
class SessionsController < FactorinLibrary::ApplicationController
  allow_unauthenticated_access only: %i[new create]
  # Each attempt costs a password hash, so a client gets ten every few minutes.
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to login_path, alert: t("sessions.create.throttled") }

  # GET /login. A server with no login yet makes its first on the first-run
  # page (FirstRunsController).
  def new
    return redirect_to(first_run_path) unless User.exists?

    redirect_to root_path if authenticated?
  end

  # POST /session
  def create
    user = User.authenticate_by(email: params[:email].to_s, password: params[:password].to_s)
    if user
      # Read before the session is replaced, which forgets it.
      destination = after_authentication_url
      start_new_session_for(user)
      redirect_to destination
    else
      flash.now[:alert] = t("sessions.new.invalid")
      render :new, status: :unprocessable_content
    end
  end

  # DELETE /session
  def destroy
    terminate_session
    redirect_to login_path, status: :see_other, notice: t("sessions.destroy.signed_out")
  end
end
