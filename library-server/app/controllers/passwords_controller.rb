# Resetting a forgotten password, as Rails's authentication generator writes
# it: the sign-in page links to a form that emails a link
# (PasswordsMailer), and the link's page sets a new password and ends every
# session the login had. The form says the same whether or not the email has a
# login, so it tells nobody which addresses do.
class PasswordsController < FactorinLibrary::ApplicationController
  allow_unauthenticated_access
  before_action :set_user_by_token, only: %i[edit update]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_password_path, alert: t("sessions.create.throttled") }

  # GET /passwords/new
  def new
  end

  # POST /passwords
  def create
    if (user = User.find_by(email: params[:email].to_s.strip.downcase))
      PasswordsMailer.reset(user).deliver_later
    end

    redirect_to login_path, notice: t(".sent")
  end

  # GET /passwords/:token/edit
  def edit
  end

  # PATCH /passwords/:token
  def update
    if params[:password].blank?
      @user.errors.add(:password, :blank)
    elsif @user.update(params.permit(:password, :password_confirmation))
      @user.sessions.destroy_all
      return redirect_to(login_path, notice: t(".reset"))
    end

    render :edit, status: :unprocessable_content
  end

  private

  def set_user_by_token
    @user = User.find_by_password_reset_token!(params[:token])
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    redirect_to new_password_path, alert: t("passwords.edit.invalid")
  end
end
