# frozen_string_literal: true

# The library's own page, at /:library_slug: its name, and a recap of each
# kind of thing in it, the most recently changed first, each with the way to
# the kind's whole list and to making one.
#
# One page for every member. A role that reaches the whole library sees all
# of it; a custom member sees the same page over the rows their grants let
# them open (ReachableLibraries#index_rows), the same scope the tree reads.
#
# A host that serves a library root without a slug in the URL answers for a
# request that names no library (#no_library), through the
# :library_root_controller load hook; the engine's answer is a 404.
class LibraryRootController < FactorinLibrary::ApplicationController
  # The named calls a host answers, doing what the library does by default.
  # In a module of their own, so a host's module included after it wins.
  module HostCalls
    private

    # A request naming no library, where the person reaches none yet.
    def no_library = render_not_found
  end

  include ContentAccessControl
  include LibraryPaths
  include HostCalls

  grant_scoped_reads :show

  # How many of each kind the recap shows.
  RECAP = 5

  # The kinds the page recaps, in the order the tree's menu offers them.
  KINDS = {
    "attachment" => AttachmentIndex,
    "note" => NoteIndex,
    "prompt" => PromptIndex,
    "skill" => SkillIndex
  }.freeze

  def show
    # A slug in the URL is the authority for which library this is: one that
    # names nothing this person reaches is a 404, never another library's page.
    return render_not_found if library_slug_present? && current_library.nil?
    return no_library if current_library.nil?
    return render_not_found unless current_library_reachable?

    @sections = KINDS.map { |kind, index_class| section_for(kind, index_class) }
    @admin = !!current_membership&.library_role&.manages?
  end

  private

  # One kind's recap: how many the library holds, counted before the recap
  # caps the list, and the most recent of them.
  def section_for(kind, index_class)
    scope = index_class.active.where(library_id: current_library.id)
    # The library's own files: a mirror's are set aside, and a skill's have no
    # row here at all. A mirrored skill is still a skill.
    scope = scope.outside_mirrors unless kind == "skill"
    rows = ReachableLibraries.for(current_user).index_rows(scope, current_library,
      by: (kind == "skill") ? :folder_id : :content_item_id)

    {kind: kind, count: rows.count, records: rows.order(updated_at: :desc).limit(RECAP).to_a}
  end

  ActiveSupport.run_load_hooks(:library_root_controller, self)
end
