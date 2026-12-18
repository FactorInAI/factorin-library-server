class NoteIndexer < ContentIndexerBase
  def self.kind = Note.kind

  def self.facade_class = Note

  def self.index_class = NoteIndex

  # A note declares nothing: a prompt converted to a note keeps its file but
  # loses the requirement rows its declaration projected.
  #
  # A skill's SKILL.md is a note too, and whatever surface saved it (the
  # editor, MCP, a mirror sync), the skill it describes is indexed again, so
  # its label, description and requirements follow the file at once.
  def self.apply!(owner)
    super.tap do
      RequirementsProjector.apply!(owner)
      folder = owner.folder
      if owner.name == SkillSchemaV1::REQUIRED_FILE && folder&.skill? && !folder.is_archived?
        SkillIndexer.apply!(folder)
      end
    end
  end
end
