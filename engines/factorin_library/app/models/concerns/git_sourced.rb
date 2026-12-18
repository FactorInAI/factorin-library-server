# Mixed into a model that can be backed by an external Git repository.
#
# On a Folder the GitSource row is a *mirror*: the folder's subtree is a
# read-only materialization of the repository (or the `source_path` subtree of
# it) at `ref`, and the skills inside it are discovered by the sync. See
# FolderGitSyncer and Folder#mirror?. A host that mixes this into a model of
# its own decides what a source means there; it is never a mirror.
#
# A content item is never git-sourced on its own: it inherits provenance from
# the nearest enclosing mirror (ContentItem#enclosing_mirror).
module GitSourced
  extend ActiveSupport::Concern

  included do
    has_one :git_source, as: :sourceable, dependent: :destroy
    accepts_nested_attributes_for :git_source, allow_destroy: true,
      reject_if: ->(attrs) { attrs[:source].blank? || attrs[:source] == "local" }

    delegate :source, :source_url, :source_path, :ref,
      :default_branch, :head_commit_sha, :synced_at, :synced?,
      :is_syncing, :is_syncing?,
      to: :git_source, allow_nil: true
  end

  def github?
    git_source&.github? || false
  end

  def local?
    !github?
  end

  def git_sourced?
    github?
  end

  def build_or_find_git_source(attrs = {})
    git_source || build_git_source(attrs.reverse_merge(source: "local"))
  end
end
