# Signing in, as Rails's authentication generator writes it: a session is a
# row (Session) a signed, HTTP-only cookie names, resumed on each request into
# Current. The library engine asks this host who is signed in through
# #current_user and #authenticated?, and to send a visitor to sign in through
# #request_authentication.
module Authentication
  extend ActiveSupport::Concern

  included do
    before_action :require_authentication
    helper_method :current_user, :authenticated?
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private

  def current_user = resume_session&.user

  def authenticated? = resume_session.present?

  def require_authentication
    resume_session || request_authentication
  end

  def resume_session
    Current.session ||= find_session_by_cookie
  end

  def find_session_by_cookie
    Session.find_by(id: cookies.signed[:session_id]) if cookies.signed[:session_id]
  end

  # A page asks for sign-in and comes back to it after; anything else (a
  # fetch, a JSON request) is answered 401.
  def request_authentication
    respond_to do |format|
      format.html do
        session[:return_to_after_authenticating] = request.url if request.get? || request.head?
        redirect_to login_path
      end
      format.any { head :unauthorized }
    end
  end

  def after_authentication_url
    session.delete(:return_to_after_authenticating) || root_url
  end

  def start_new_session_for(user)
    user.sessions.create!(user_agent: request.user_agent, ip_address: request.remote_ip).tap do |session|
      Current.session = session
      cookies.signed.permanent[:session_id] = {value: session.id, httponly: true, same_site: :lax}
    end
  end

  def terminate_session
    Current.session&.destroy
    cookies.delete(:session_id)
  end
end
