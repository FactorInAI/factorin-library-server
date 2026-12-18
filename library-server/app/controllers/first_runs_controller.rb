# The first-run page: while the server has no login, "/" and the sign-in page
# send everyone here to make the first, who is the server's admin, and its
# first library (FirstRun). Once there is a login, the page is gone.
class FirstRunsController < FactorinLibrary::ApplicationController
  allow_unauthenticated_access
  before_action :prevent_repeats

  # GET /first_run
  def show
    @first_run = FirstRun.new
  end

  # POST /first_run
  def create
    @first_run = FirstRun.new(params.expect(first_run: %i[name email password password_confirmation library_name]))

    if (user = @first_run.save)
      start_new_session_for(user)
      remember_library!(@first_run.library)
      redirect_to library_root_path(@first_run.library.slug), notice: t(".welcome")
    else
      render :show, status: :unprocessable_content
    end
  end

  private

  def prevent_repeats
    redirect_to root_path if User.exists?
  end
end
