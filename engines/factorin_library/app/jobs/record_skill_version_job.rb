# frozen_string_literal: true

# Appends a whole-skill version after a local write touched a file in a skill.
#
# Every local write path, whatever surface a host serves it through, funnels
# into ContentVersion creation and ContentItem destruction, and none of them
# should have to know what a skill is. The models enqueue this from their
# after_commit hooks; SkillVersioner's tree checksum makes a burst of
# edits collapse into one version per settled state rather than one per
# keystroke. The mirror sync does not use this: it records synchronously,
# inside its own transaction, with the commit it came from.
#
# Once recorded, the version is announced (LibraryChanges.skill_recorded), so
# a host that keeps something of its own from a skill's files picks up the
# save at once.
class RecordSkillVersionJob < ApplicationJob
  queue_as :default

  discard_on ActiveRecord::RecordNotFound
  discard_on SkillVersioner::NotASkillError

  def perform(folder_id, source: "editor", user_id: nil)
    folder = Folder.active.find(folder_id)
    return unless folder.skill?
    # A mirror's skills are versioned by the sync, with the commit.
    return if folder.in_mirror?

    version = SkillVersioner.record!(folder, source: source, user: user_id && User.find_by(id: user_id))
    LibraryChanges.skill_recorded(folder: folder, version: version)
  end
end
