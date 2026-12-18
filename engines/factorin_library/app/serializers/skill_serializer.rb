# The JSON a skill facade is returned as when the web form is submitted as JSON
# (create/update). The picker uses SkillIndexSerializer.
class SkillSerializer
  def initialize(skill)
    @skill = skill
  end

  def as_json(*)
    {
      id: skill.id,
      name: skill.name,
      label: skill.label,
      path: skill.path,
      description: skill.description,
      tree: skill.tree,
      created_at: skill.created_at,
      updated_at: skill.updated_at
    }
  end

  private

  attr_reader :skill
end
