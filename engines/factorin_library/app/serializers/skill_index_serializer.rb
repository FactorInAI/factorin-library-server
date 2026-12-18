class SkillIndexSerializer
  def initialize(skill_index)
    @skill_index = skill_index
  end

  def as_json(*)
    {
      # A skill is a Folder; its id (and the id a prompt's skill
      # requirements reference) is the folder id.
      id: skill_index.folder_id,
      name: skill_index.name,
      label: skill_index.label.presence || skill_index.name,
      # See PromptIndexSerializer: `path` is the URL, this is the library.
      library_path: skill_index.path,
      description: skill_index.description,
      created_at: skill_index.created_at,
      updated_at: skill_index.updated_at
    }
  end

  private

  attr_reader :skill_index
end
