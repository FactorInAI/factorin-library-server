# frozen_string_literal: true

# Switching libraries (POST /libraries/:library_slug/switch): the library in
# the URL becomes the one "/" opens (#remember_library!), and the person
# lands in it, or back where `return_to` says. Any member may switch to a
# library they belong to, a custom member included, whose landing shows
# only their folders.
class LibrarySwitchesController < FactorinLibrary::ApplicationController
  grant_scoped_reads :create
  # Remembering a library writes nothing in it.
  skip_read_only_guard!

  # POST /libraries/:library_slug/switch
  def create
    return render_not_found unless current_library_member?

    remember_library!(current_library)
    redirect_to url_from(params[:return_to]) || library_root_path(current_library.slug), status: :see_other
  end

  ActiveSupport.run_load_hooks(:library_switches_controller, self)
end
