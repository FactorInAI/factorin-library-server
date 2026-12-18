# frozen_string_literal: true

# The skill's own ledger: one row per SkillVersion, newest first. A row names
# the whole tree — every file pinned to a content version — so this is the
# history of the skill as a unit, where SKILL.md's page shows only its own.
#
# Roll back appends a new version that restores the target's tree; it is
# offered for any version but the current one, and never under a mirror, where
# the way back is to move the mirror's ref.
#
# A host says more about who wrote a version (#attribution, drawn where the
# author's name goes, nil for none) and what the rows load (#preloads), from a
# module prepended through the :versions_skill_history_component load hook,
# reading #skill and #versions. The history is drawn a page at a time
# (Versions::Paging).
class Versions::SkillHistoryComponent < FactorinLibrary::Component
  include Versions::Paging

  # editable: whether the viewer may write the skill, and so roll it back.
  # before: the page to draw, as Versions::Paging counts them; nil for the
  # newest. lazy: draw only the frame the newest page loads into, when shown.
  def initialize(skill:, editable: false, before: nil, lazy: false)
    @skill = skill
    @editable = editable
    @before = before&.to_i
    @lazy = lazy
  end

  attr_reader :skill, :editable

  def folder = skill.folder

  def history_scope = folder.skill_versions.includes(*preloads)

  def history_path(before: nil) = LibraryPathBuilder.page_path(folder, library: folder.library, mode: "history", before: before)

  def frame_owner = folder

  def preloads = [:user]

  # Drawn in place of the author's name, or nil.
  def attribution(_version) = nil

  # The newest version, whichever page is drawn.
  def current_version_number
    @current_version_number ||= folder.skill_versions.maximum(:version_number)
  end

  def current?(version) = version.version_number == current_version_number

  # #contents_mirrored?, which is the predicate SkillVersioner.rollback! itself
  # guards on — a rollback rewrites the skill's FILES, and those are the
  # repository's anywhere under a mirror, the root included.
  def rollbackable?(version)
    editable && !current?(version) && !folder.contents_mirrored?
  end

  def rollback_path(version)
    helpers.rollback_version_skill_path(skill, version_number: version.version_number)
  end

  def verb(version) = Versions::Verbs.for(version)

  # The commit this state was seen at, linked upstream when the mirror is known.
  def commit_url(version)
    mirror = folder.enclosing_mirror
    return nil unless mirror && version.git_synced?

    "#{mirror.git_source.source_url.to_s.delete_suffix(".git")}/commit/#{version.git_head_commit_sha}"
  end

  def file_count(version) = version.manifest.size

  ActiveSupport.run_load_hooks(:versions_skill_history_component, self)
end
