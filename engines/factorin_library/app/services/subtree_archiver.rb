# The one place that knows what archiving takes away besides the flag itself.
#
# Archiving a row is `is_archived = true` and nothing else on the row — but
# rows elsewhere point at it and stop making sense: its requirement rows and
# the rows that require it (ContentRequirement — nothing can require what is
# archived), its links and the links to it (ContentLink: a link to what is
# archived is broken), and the index rows that list it, which carry their own
# archived mark so a listing never loads the row to find out.
#
# Three callers, one implementation: the single-record `after_update`
# callbacks on Folder and ContentItem, and Folder#archive_descendants, whose
# bulk `update_all` skips those callbacks and so must do their work here.
# FolderManager#convert_to_folder! uses the requirement half alone, since a
# skill that becomes a plain folder is not archived, just no longer requirable.
class SubtreeArchiver
  ITEM_INDEXES = [NoteIndex, PromptIndex, AttachmentIndex].freeze

  # Requirement cleanup plus the archived mark on every index row for the
  # given folders (as skills) and content items (as prompts).
  def self.cleanup!(folder_ids: [], content_item_ids: []) = new(folder_ids: folder_ids, content_item_ids: content_item_ids).call

  # Only the requirement rows: skills keyed by folder id, prompts by item id.
  def self.drop_requirements!(folder_ids: [], content_item_ids: []) = new(folder_ids: folder_ids, content_item_ids: content_item_ids).drop_requirements!

  def initialize(folder_ids: [], content_item_ids: [])
    @folder_ids = Array(folder_ids).compact
    @content_item_ids = Array(content_item_ids).compact
  end

  def call
    drop_requirements!
    drop_grants!
    LinkProjector.targets_gone!(item_ids: @content_item_ids, folder_ids: @folder_ids)
    SkillIndex.where(folder_id: @folder_ids).update_all(is_archived: true) if @folder_ids.any?
    if @content_item_ids.any?
      ITEM_INDEXES.each { |index| index.where(content_item_id: @content_item_ids).update_all(is_archived: true) }
    end
  end

  # A grant names a folder someone reaches, and an archived folder is gone,
  # so its grants go with it rather than wait on a restore: no grant ever
  # names an archived folder. delete_all skips LibraryGrant's callbacks, so
  # the request's memo of grants is dropped here.
  def drop_grants!
    return if @folder_ids.empty?

    LibraryGrant.where(folder_id: @folder_ids).delete_all
    EffectiveRole.reset
  end

  # Only requirement rows go. A host's own records of a skill having been used
  # are not requirements and stay: a record is not a cache, and retiring a
  # skill must not erase that it was used.
  #
  # An archived file requires nothing, so its rows go. A file that requires an
  # archived skill keeps its row, unresolved: the declaration still names the
  # skill, so the file shows it as unresolved, and restoring the skill resolves it again.
  def drop_requirements!
    if @folder_ids.any?
      ContentRequirement.where(content_type: "Folder", content_id: @folder_ids).delete_all
      ContentRequirement.skills.where(requirement_id: @folder_ids).update_all(requirement_id: nil, updated_at: Time.current)
    end
    ContentRequirement.where(content_type: "ContentItem", content_id: @content_item_ids).delete_all if @content_item_ids.any?
  end
end
