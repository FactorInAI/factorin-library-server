# frozen_string_literal: true

class Requirements::PromptSkillsComponent < FactorinLibrary::Component
  # selected: the picker as a form posted it (a JSON list of skill ids, or
  # the list), on the page a refused save comes back to; nil draws what the
  # prompt requires. user: the person the page is drawn for, the signed-in
  # one by default.
  def initialize(form:, prompt:, readonly: false, selected: nil, user: nil)
    @form = form
    @prompt = prompt
    @readonly = readonly
    @selected = selected
    @user = user
  end

  attr_reader :form, :prompt, :readonly

  def requirements
    return ContentRequirement.none unless prompt&.item

    @requirements ||= prompt.item.content_requirements.skills.resolved
  end

  # The skills the picker shows, in order: the posted choice when there is
  # one, else the prompt's own.
  def skill_ids
    @skill_ids ||= posted_ids || requirements.map(&:requirement_id)
  end

  def skill_indexes
    return [] if skill_ids.empty?

    # requirement_id points at the skill's Folder row; the index is keyed the same way.
    @skill_indexes ||= SkillIndex.active.where(folder_id: skill_ids).index_by(&:folder_id)
  end

  def ordered_skill_indexes
    skill_ids.filter_map { |id| skill_indexes[id] }
  end

  def render?
    !readonly || requirements.any? || issues.render?
  end

  # The skill paths the file declares that this library cannot use.
  def issues
    @issues ||= Requirements::IssuesComponent.new(owner: prompt&.item, section: :skills, scope: "prompt", readonly: readonly)
  end

  # Nil when nothing was posted, or what was posted is not a list. Held to
  # the prompt's library, as the save holds it (PromptsController), and to
  # what the person may be shown there: a skill they can read, or one the
  # prompt requires already, which this page names for them anyway. An id
  # posted for any other skill draws nothing, so the page a refused save
  # comes back to names no skill outside the person's folders.
  def posted_ids
    return if @selected.blank? || readonly

    ids = @selected.is_a?(String) ? JSON.parse(@selected) : Array(@selected)
    ids = Array(ids).map(&:to_s).select(&:present?)
    library_id = prompt&.item&.library_id
    return [] unless library_id

    posted = Folder.active.skills.where(library_id: library_id, id: ids)
    shown = posted.where(id: requirements.map(&:requirement_id))
    shown = shown.or(posted.merge(ReachableLibraries.for(user).folders)) if user
    shown.pluck(:id).sort_by { ids.index(it) }
  rescue JSON::ParserError
    nil
  end

  def user = @user || helpers.current_user

  def search_skills_url
    helpers.search_skills_path
  end
end
