# Where a mirror (a Folder) comes from in Git. A host may back records of its
# own with a source too (GitSourced).
#
# What a sync authenticates with is the host's to say, through
# FactorinLibrary.config.git_token, which is handed this row; a host that
# answers nothing reads public repositories. A host adds to a source through
# the :git_source load hook.
class GitSource < ApplicationRecord
  SOURCES = %w[local github].freeze

  belongs_to :sourceable, polymorphic: true

  # `default_branch` is the ref the source tracks. For a mirror it may be a
  # branch, a tag or a commit SHA: pinning a mirror to a tag is how a published skill
  # gets a stable version, and it costs nothing beyond accepting a tag where a
  # branch is accepted. `ref` is the name that reads correctly for a mirror.
  alias_attribute :ref, :default_branch

  # The ref a sync reads. A host that writes a mirror's changes to a branch
  # of its own answers that branch while it stands; a mirror otherwise
  # follows the ref it was given.
  def sync_ref = ref

  # Mirrors that asked to be kept in sync; SyncMirrorsJob pulls them nightly.
  scope :auto_synced, -> { where(auto_sync: true) }

  validates :source, inclusion: {in: SOURCES}
  validates :source_url, presence: true, if: :github?
  validates :source_url, length: {maximum: 1020}
  validates :source_url, format: {
    with: /\Ahttps:\/\/github\.com\/[\w.-]+\/[\w.-]+(?:\.git)?\z/,
    message: "must be a valid GitHub repository URL"
  }, allow_blank: true
  validates :default_branch, presence: true
  validates :default_branch, length: {maximum: 255}
  validates :default_branch, format: {
    with: /\A[a-zA-Z0-9._\-\/]+\z/,
    message: "must contain only letters, numbers, dots, hyphens, underscores, or slashes"
  }, allow_blank: true
  validates :source_path, length: {maximum: 510}, allow_blank: true
  validates :head_commit_sha, format: {with: /\A\h{7,64}\z/}, allow_blank: true
  validate :mirrors_do_not_nest

  before_validation :set_defaults

  def github?
    source == "github"
  end

  # "owner/repo" parsed from a GitHub source_url, or nil for a non-GitHub or
  # unparseable URL. The source_url format validation already constrains the
  # shape, so this is a straight extraction.
  def github_slug
    return nil unless github?
    m = source_url.to_s.match(%r{github\.com/([\w.-]+?)/([\w.-]+?)(?:\.git)?/?\z})
    m && "#{m[1]}/#{m[2]}"
  end

  def local?
    source == "local"
  end

  def is_syncing?
    is_syncing
  end

  # A mirror that has been brought to a commit at least once.
  def synced?
    head_commit_sha.present?
  end

  def short_head_commit_sha
    head_commit_sha.to_s[0, 7].presence
  end

  # The subtree of the repository this source materializes, normalized: no
  # surrounding slashes, nil for the repository root.
  def subtree_path
    source_path.to_s.strip.delete_prefix("/").delete_suffix("/").presence
  end

  # Where a person can look at the mirrored subtree upstream.
  def github_tree_url
    return nil unless github?
    [source_url.to_s.delete_suffix(".git"), "tree", ref, subtree_path].compact.join("/")
  end

  # Records what the mirror now reflects. Kept here so the sync has one call to
  # make and the two columns cannot drift apart. `read_ref: false` is a sync
  # that read the commit it already reflects rather than its ref (the dating
  # pass), which says nothing about how current the mirror is, so the time is
  # left as it was.
  def record_sync!(head_commit_sha, read_ref: true)
    update!(head_commit_sha: head_commit_sha, **(read_ref ? {synced_at: Time.current} : {}))
  end

  private

  def set_defaults
    self.source ||= "local"
    self.default_branch ||= "main" if local?
  end

  # Two provenance roots for one file is what whole-folder mirroring rules
  # out: a mirror cannot sit inside another mirror, and a folder
  # that already holds a mirror cannot become one. Same rule and same shape as
  # "a skill cannot live inside a skill".
  def mirrors_do_not_nest
    return unless github? && sourceable.is_a?(Folder)

    folder = sourceable
    if folder.ancestors.any?(&:mirror?)
      errors.add(:base, "#{folder.name} is inside a mirror already; a mirror cannot nest in another mirror")
    elsif folder.persisted? && folder.descendant_mirrors.exists?
      errors.add(:base, "#{folder.name} already contains a mirror; a mirror cannot nest in another mirror")
    end
  end

  # Host additions. Last, so they sit above the defaults declared here.
  ActiveSupport.run_load_hooks(:git_source, self)
end
