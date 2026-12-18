# Shared index action body for content-kind controllers (skills, prompts,
# notes, attachments). Renders the searchable content_items/index page at
# /:library_slug?kind=<kind>.
# One page for every member: ReachableLibraries#index_rows gives a member who
# reaches the whole library its rows, and a custom member only the rows their
# grants let them open.
module ContentKindIndex
  extend ActiveSupport::Concern

  private

  def render_content_index(kind, index_class)
    return render_not_found unless current_library_reachable?

    # The same rows the library page recaps for this kind: live, and for a
    # file kind the library's own rather than a mirror's
    # (IndexRow.outside_mirrors). A mirrored skill is still a skill.
    scope = index_class.active.where(library: current_library)
    scope = scope.outside_mirrors unless kind == :skill
    @items = ReachableLibraries.for(current_user).index_rows(
      scope, current_library,
      by: (kind == :skill) ? :folder_id : :content_item_id
    )

    @kind = kind
    @items = @items.order(:name)
    render "content_items/index"
  end
end
