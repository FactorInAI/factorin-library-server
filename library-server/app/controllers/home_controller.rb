# "/": the library a signed-in person opens. The library's own page is the
# engine's, at its slug (LibraryRootController), so this sends a person there;
# somebody who reaches no library yet makes one (LibrariesController). A
# visitor who is not signed in gets the sign-in page itself, answered 200
# rather than by a redirect, so the server's front door is a page and
# carries the icons in its head. A server with no login yet sends everyone to
# the first-run page (FirstRunsController).
class HomeController < FactorinLibrary::ApplicationController
  allow_unauthenticated_access only: :show

  # GET /
  def show
    return redirect_to(first_run_path) unless User.exists?
    return render("sessions/new") unless authenticated?

    redirect_to current_library ? library_root_path(current_library.slug) : new_library_path
  end
end
