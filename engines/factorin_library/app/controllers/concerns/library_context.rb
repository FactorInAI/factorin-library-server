# The request's library, held on the controller as #current_library.
#
# The library is, in order:
#   1. the one the URL names (/:library_slug/..., or the settings pages'
#      /libraries/:library_admin_slug/...);
#   2. the library_id cookie's, while the person can still reach it;
#   3. #default_library: the first library they joined;
#   4. none, for someone who reaches no library yet.
#
# remember_library! is the one writer of the cookie, and every landing calls
# it: an accepted invitation, a switch, a library just made.
#
# A host adds to this through the :library_context load hook, as a module
# prepended here: what it keeps beside the library (#current_library=), the
# library it opens first for somebody with no cookie (#default_library), and
# where a slug nobody can reach sends a page (#library_from_slug_missing).
module LibraryContext
  extend ActiveSupport::Concern

  included do
    # Ahead of every other callback but the format, which the base controller
    # prepends after this, so what a host keeps beside the library is in
    # place before anything reads it.
    prepend_before_action :set_library_context
    helper_method :current_library
  end

  private

  def current_library = @current_library

  # Where the context is written. A host that keeps the library somewhere
  # else as well extends this and calls super.
  def current_library=(library)
    @current_library = library
  end

  def set_library_context
    return if performed?

    library = library_slug_present? ? library_from_slug : (library_from_cookie || default_library)
    return if performed?

    self.current_library = library
  end

  def library_slug_param = params[:library_slug] || params[:library_admin_slug]

  def library_slug_present? = library_slug_param.present?

  # The library the URL names, through the person's membership of it. A
  # custom member reaches no page about the library as a whole, so for them it
  # is found only on an action that answers for one record (GrantScoped) and
  # is missing everywhere else, the same answer a stranger gets.
  def library_from_slug
    return Library.find_by_slug(library_slug_param) unless authenticated?

    library = current_user.libraries.find_by_slug!(library_slug_param)
    raise ActiveRecord::RecordNotFound unless grant_scoped_action? || ReachableLibraries.for(current_user).whole?(library)
    library
  rescue ActiveRecord::RecordNotFound
    redirect_from_former_slug || library_from_slug_missing
    nil
  end

  # A slug the library was at before (LibrarySlugRedirect) sends a read of any
  # page under it to the same page under the current slug, for a member; to
  # anyone else it is missing like any other, so a stranger learns no address.
  def redirect_from_former_slug
    return unless request.get? || request.head?

    library = current_user.libraries.joins(:slug_redirects)
      .merge(LibrarySlugRedirect.by_normalized_slug(library_slug_param)).first
    return unless library

    path = path_under_slug(library.slug)
    redirect_to path, status: :moved_permanently if path
  end

  # The request's path and query with the segment the slug came from replaced
  # by `slug`, or nil if no segment decodes to it. The segment is matched as
  # the client sent it, escapes and all (`/or%63hard` is `orchard` to the
  # route), so the rest of the path keeps its own escapes untouched.
  def path_under_slug(slug)
    path, query = request.fullpath.split("?", 2)
    [%r{\A(/libraries/)([^/]+)}, %r{\A(/)([^/]+)}].each do |pattern|
      match = pattern.match(path)
      next unless match && Rack::Utils.unescape_path(match[2]).casecmp?(library_slug_param)

      return [match[1] + slug + match.post_match, query].compact.join("?")
    end
    nil
  end

  # Where a request goes when the slug names no library this viewer can
  # reach: the 404 a stranger gets, so nobody learns which slugs are taken.
  def library_from_slug_missing
    render_not_found
  end

  # The last library this person was in.
  def library_from_cookie
    return unless authenticated?

    id = library_cookie_id
    library = Library.find_by(id: id) if id
    library if library && ReachableLibraries.for(current_user).reaches?(library)
  end

  def library_cookie_id = cookies.signed[:library_id]

  # Where "/" goes for somebody with no cookie: the first library they
  # joined. Nil for somebody who reaches none.
  def default_library
    return unless authenticated?

    current_user.libraries.order(LibraryMembership.arel_table[:created_at]).first
  end

  # Makes `library` the one "/" opens, and answers it.
  def remember_library!(library)
    cookies.signed.permanent[:library_id] = {value: library.id, httponly: true, same_site: :lax}
    library
  end

  ActiveSupport.run_load_hooks(:library_context, self)
end
