# Shared apply! shape for every indexer: build the index row from the owner's
# facade, then update-in-place or create. The owner is the row the index
# points back at — a content item for note, prompt and attachment, a folder
# for a skill — and owner_key names the column that points. Subclasses supply
# kind, facade_class and index_class.
class ContentIndexerBase
  def self.kind = raise NotImplementedError, "#{name}.kind must be defined"

  def self.facade_class = raise NotImplementedError, "#{name}.facade_class must be defined"

  def self.index_class = raise NotImplementedError, "#{name}.index_class must be defined"

  def self.owner_key = :content_item_id

  # A file inside a skill belongs to the skill: still a note, a prompt or an
  # attachment, but not one of the *library's*, so it gets no row of its own
  # kind and stays out of the library page, the kind's listing and its search.
  # The skill's row (SkillIndex) stands for all of them. Here rather than at
  # the call sites so it holds for a conversion, a move and an MCP write into
  # a skill folder alike. The other container a file can belong to, a mirror,
  # keeps its rows and is set aside at read time instead: IndexRow.outside_mirrors
  # says why the two halves differ.
  #
  # A skill's own owner is its folder, and a skill folder is `in_skill?` of
  # itself, so the rule is asked of content items only.
  def self.skip?(owner) = owner.is_a?(ContentItem) && owner.folder&.in_skill?

  # Moving a file into a skill has to take away the row it already had, or the
  # leak survives the move.
  def self.skip!(owner)
    index_class.where(owner_key => owner.id).destroy_all
    nil
  end

  # The row's columns. A host adds its own through the :content_indexer load
  # hook, by prepending to this.
  def self.index_data(owner) = facade_class.facade_from(owner).extract_index

  def self.apply!(owner)
    raise ArgumentError, "Expected #{kind}, got #{owner.kind.inspect}" unless owner.kind == kind

    project!(owner)
    return skip!(owner) if skip?(owner)

    index_data = index_data(owner)
    # Deliberately not filtered by .active, so re-indexing an archived owner
    # updates its row instead of inserting a second one.
    index = index_class.find_by(owner_key => owner.id)

    if index.present?
      index.update!(index_data.merge(updated_at: Time.current))
    else
      index_class.create!(index_data)
    end
  end

  # What every save of a file projects beside its index row, a file inside a
  # skill's included: what a ranked search reads of it
  # (ContentSearchDocument), when its frontmatter says it was written
  # (WrittenAt), the links its body writes (LinkProjector), and the links
  # elsewhere that it may be what they name.
  def self.project!(owner)
    return unless owner.is_a?(ContentItem)

    ContentSearchDocument.project!(owner)
    WrittenAt.project!(owner)
    LinkProjector.apply!(owner)
    return if owner.is_archived?

    # Created or brought back: a link by its name may name it now.
    LinkProjector.target_changed!(owner, namespace: owner.previously_new_record? || owner.saved_change_to_is_archived?)
  end

  ActiveSupport.run_load_hooks(:content_indexer, self)
end
