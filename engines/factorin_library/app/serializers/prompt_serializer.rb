# A prompt as JSON, for a page asked for it.
class PromptSerializer
  def initialize(prompt)
    @prompt = prompt
  end

  def as_json(*) = attributes

  # A host adds what it keeps in a prompt through the :prompt_serializer load
  # hook, over this.
  def attributes
    {
      id: prompt.id,
      name: prompt.name,
      path: prompt.path,
      body: prompt.body,
      input_schema: prompt.input_schema,
      output_schema: prompt.output_schema,
      required_skills: required_skills_json,
      created_at: prompt.created_at,
      updated_at: prompt.updated_at
    }
  end

  private

  attr_reader :prompt

  def required_skills_json
    skill_ids = prompt.item.content_requirements.skills.resolved.pluck(:requirement_id)
    return [] if skill_ids.empty?

    indexes_by_folder = SkillIndex.active.where(folder_id: skill_ids).index_by(&:folder_id)

    skill_ids.filter_map { |skill_id|
      si = indexes_by_folder[skill_id]
      next unless si
      {id: skill_id, name: si.name}
    }
  end

  ActiveSupport.run_load_hooks(:prompt_serializer, self)
end
