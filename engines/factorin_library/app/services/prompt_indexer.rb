class PromptIndexer < ContentIndexerBase
  def self.kind = Prompt.kind

  def self.facade_class = Prompt

  def self.index_class = PromptIndex

  # A prompt's requirements are projected from its frontmatter on every
  # index (RequirementsProjector), including a prompt inside a skill, which
  # gets no index row of its own but still declares.
  def self.apply!(owner)
    super.tap { RequirementsProjector.apply!(owner) }
  end
end
