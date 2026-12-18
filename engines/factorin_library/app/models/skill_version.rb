# One state of a whole skill: a manifest pinning every file in the skill's
# subtree to a content version, so the tree a person read — or wants
# back — can be named by one number and rebuilt from the per-file histories
# that already exist. No bytes live here.
#
# Append-only, like ContentVersion. The one in-place write is
# `restamp_commit!`: the same tree state seen at a new upstream commit is
# metadata about the state, not a new state (see SkillVersioner.record!).
class SkillVersion < ApplicationRecord
  include VersionSourceLabel

  belongs_to :folder
  belongs_to :user, optional: true

  SOURCES = ContentVersion::SOURCES

  validates :version_number, presence: true, uniqueness: {scope: :folder_id}
  validates :manifest, :checksum, presence: true
  validates :source, inclusion: {in: SOURCES}, allow_nil: true
  validates :git_head_commit_sha, format: {with: /\A\h{7,64}\z/}, allow_blank: true

  before_update :prevent_update

  scope :newest_first, -> { order(version_number: :desc) }

  def git_synced? = git_head_commit_sha.present?

  def short_git_head_commit_sha = git_head_commit_sha.to_s[0, 7].presence

  # Paths in the manifest, as Skill#tree flattens them ("references/x.yml").
  def paths = manifest.keys.sort

  # The content versions this manifest points at, keyed by path. A file whose
  # item has since been destroyed is absent; its checksum is still in the
  # manifest, which is what makes the row a record rather than a cache.
  def content_versions
    ids = manifest.values.map { |entry| entry["content_item_id"] }
    numbers_by_item = manifest.values.to_h { |entry| [entry["content_item_id"], entry["version_number"]] }
    rows = ContentVersion.where(content_item_id: ids).select { |cv| numbers_by_item[cv.content_item_id] == cv.version_number }
    by_item = rows.index_by(&:content_item_id)
    manifest.transform_values { |entry| by_item[entry["content_item_id"]] }.compact
  end

  # The same tree state at a new upstream commit. update_columns because this
  # records something about the version rather than changing it.
  def restamp_commit!(sha)
    return self if git_head_commit_sha == sha
    update_columns(git_head_commit_sha: sha)
    self
  end

  private

  def prevent_update
    raise ActiveRecord::ReadOnlyRecord, "SkillVersion is append-only"
  end

  # Host additions.
  ActiveSupport.run_load_hooks(:skill_version, self)
end
