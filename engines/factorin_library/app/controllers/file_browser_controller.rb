# frozen_string_literal: true

# The library's tree, for the sidebar beside every library page
# (FileBrowser::ShellComponent), which loads it as a lazy frame so the page is
# never held up by it.
#
# One tree for every member. It is the whole library for a role that reaches
# it; a custom member's is the same tree narrowed to what their grants cover
# (VisibleLibrary), each folder hung where its path says.
class FileBrowserController < FactorinLibrary::ApplicationController
  grant_scoped_reads :tree

  # GET /:library_slug/sidebar_nav
  def tree
    return render_not_found unless current_library_reachable?

    render layout: false
  end
end
