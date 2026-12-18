# frozen_string_literal: true

# A skill's history as a unit, a page at a time, drawn into its tab's frame
# (Versions::SkillHistoryComponent). Rolling one back is the skill page's
# (SkillsController#rollback_version).
class SkillVersionsController < FactorinLibrary::ApplicationController
  include ContentAccessControl
  include LibraryPaths

  # Version history goes with reading (ContentAccess#histories?): whoever
  # reads the skill reads its history, a custom member through a grant
  # included, and anyone else gets the 404 a missing skill gets.
  grant_scoped_reads :index

  # GET /:library_slug/<skill path>?mode=history&before=N, handed over by
  # LibraryController with the skill's folder_id.
  def index
    folder = current_library.folders.active.skills.find_by(id: params[:folder_id])
    return render_not_found unless folder

    skill = Skill.facade_from(folder)
    return unless require_histories(skill)

    render Versions::SkillHistoryComponent.new(
      skill: skill, before: params[:before].presence,
      editable: ContentAccess.for(current_user, skill).editable?
    ), layout: false
  end
end
