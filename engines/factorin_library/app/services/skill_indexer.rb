# A skill's owner is its folder (kind "skill"), not a content item.
class SkillIndexer < ContentIndexerBase
  def self.kind = "skill"

  def self.facade_class = Skill

  def self.index_class = SkillIndex

  def self.owner_key = :folder_id

  # SKILL.md's requirement declaration is projected on every index, and a
  # skill that now sits where someone's path points resolves it. A skill
  # just created, brought back or made from a folder has come into the
  # library's names, so a link by its name resolved to another may name it
  # now (LinkProjector.target_changed!, `namespace`), as for a new file.
  def self.apply!(owner)
    super.tap do
      RequirementsProjector.apply!(owner)
      RequirementsProjector.reresolve!(owner.library_id, skill_ids: [owner.id])
      LinkProjector.target_changed!(owner,
        namespace: owner.previously_new_record? || owner.saved_change_to_is_archived? || owner.saved_change_to_kind?)
    end
  end
end
