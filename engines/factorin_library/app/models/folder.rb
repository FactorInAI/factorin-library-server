class Folder < ApplicationRecord
  # A folder of any kind can be backed by an external Git repository, which
  # makes it a mirror: see #mirror? and FolderGitSyncer.
  include GitSourced
  include NameScopes

  # A folder is a real row in the library's single namespace. `kind` is nil for an ordinary folder,
  # "skill" for a folder whose subtree is an agent skill (SKILL.md + support
  # files). `path` caches the ancestor chain's names joined with "/" so lookup
  # and uniqueness don't need a recursive query; a rename rewrites descendant
  # folder rows only — content items compute their path from folder + name.
  KINDS = [nil, "skill"].freeze

  # Folder names go into paths and URLs, same rules as content item names.
  FORBIDDEN_NAME_CHARS = %r{[/\\:]}

  self.implicit_order_column = "created_at"

  belongs_to :library
  belongs_to :parent, class_name: "Folder", optional: true, inverse_of: :children
  has_many :children, class_name: "Folder", foreign_key: :parent_id, dependent: :destroy, inverse_of: :parent
  has_many :content_items, dependent: :destroy
  # The roles members hold on this folder and what is under it (LibraryGrant).
  has_many :library_grants, dependent: :destroy
  has_one :skill_index, dependent: :destroy
  # Whole-skill versions: an append-only ledger of manifests over the subtree,
  # meaningful only while the folder is a skill (SkillVersioner).
  has_many :skill_versions, dependent: :destroy

  # Skill-specific: requirement rows key skills by folder id. A skill's
  # requirements, projected from its SKILL.md (ContentRequirement), and the
  # requirements naming it, left unresolved when it goes. What a requirement
  # resolves to besides a skill is the host's (RequirementsProjector).
  has_many :content_requirements, as: :content, dependent: :delete_all
  has_many :dependent_requirements, class_name: "ContentRequirement", as: :requirement

  after_update :cleanup_requirements_on_archive, if: -> { saved_change_to_is_archived? && is_archived? }
  after_destroy -> { ContentRequirement.unresolve!(self) }

  # No default scope: archive and restore code needs the raw rows, and
  # `unscoped` would have dropped every other condition in the chain with it.
  # Anything that feeds a listing opts in with .active.
  scope :active, -> { where(is_archived: false) }
  scope :archived, -> { where(is_archived: true) }

  scope :roots, -> { where(parent_id: nil) }
  scope :skills, -> { where(kind: "skill") }
  # Everything strictly below a path — the subtree, not the folder itself.
  scope :under_path, ->(path) { where("folders.path LIKE ?", "#{sanitize_sql_like(path)}/%") }

  scope :git_backed, -> { joins(:git_source).where.not(git_sources: {source: "local"}) }
  # The folders whose subtree is a read-only materialization of a repository.
  scope :mirrors, -> { git_backed }
  # Mirrors that asked to be kept in sync (the "Sync nightly" switch).
  scope :auto_synced_mirrors, -> { mirrors.merge(GitSource.auto_synced) }

  validates :name, presence: true
  validates :name, format: {without: FORBIDDEN_NAME_CHARS, message: "cannot contain /, \\, or :"}, if: -> { name.present? }
  validates :kind, inclusion: {in: KINDS}
  validate :skill_name_is_kebab_case, if: -> { skill? && (new_record? || name_changed? || kind_changed?) }
  validate :parent_belongs_to_same_library
  validate :parent_is_not_self_or_descendant
  validate :name_is_free_among_siblings
  validate :mirror_is_not_moved_into_a_mirror

  before_validation :compute_path
  # When the folder was archived, kept beside the flag by whatever sets it:
  # a folder put back to a point in time reads it (FolderRestorer).
  before_save :stamp_archived_at, if: :will_save_change_to_is_archived?
  after_update :rewrite_descendant_paths, if: :saved_change_to_path?

  # Finds or creates the folder chain for a slash-separated path in library's
  # library. Returns nil for a blank path (library root). Existing folders match
  # case-insensitively; missing segments are created as ordinary folders. Skill
  # folders cannot contain library items, so resolution refuses to descend into one.
  def self.find_or_create_by_path!(library:, path:)
    segments = path.to_s.delete_suffix("/").split("/").map(&:strip).reject(&:blank?)
    return nil if segments.empty?

    segments.reduce(nil) do |parent, segment|
      raise ArgumentError, "#{parent.path} is a skill" if parent&.skill?
      library.folders.active.where(parent_id: parent&.id)
        .find_by("lower(name) = ?", segment.downcase) ||
        create!(library: library, parent: parent, name: segment)
    end
  end

  def skill?
    kind == "skill"
  end

  # Why a directory segment typed into the skill editor is refused, or nil.
  # An editor-input rule, not a row invariant: an import or a git sync stores
  # whatever directory a repository has (`.github`, `v1.2`), and this is the
  # narrower shape the file form offers for a directory a person is making.
  def self.skill_directory_segment_error(segment)
    return if segment.to_s.match?(/\A[a-zA-Z0-9][a-zA-Z0-9\-_ ]*\z/)

    "Invalid directory segment '#{segment}': letters, numbers, hyphens, underscores, and spaces only"
  end

  def root?
    parent_id.nil?
  end

  # Nearest-first chain of enclosing folders, walked via parent_id — trees are
  # shallow, so a loop beats a CTE for clarity.
  def ancestors
    chain = []
    node = parent
    while node
      raise ActiveRecord::RecordNotFound, "folder cycle at #{node.id}" if chain.include?(node)
      chain << node
      node = node.parent
    end
    chain
  end

  def self_and_ancestors
    [self] + ancestors
  end

  # The skill this folder belongs to — itself if it is one, otherwise the
  # nearest enclosing skill — or nil for an ordinary folder in the library.
  # A skill cannot live inside a skill, so there is only ever one answer.
  def enclosing_skill
    self_and_ancestors.find(&:skill?)
  end

  def in_skill? = enclosing_skill.present?

  # A mirror is a folder whose git source is a GitHub repository: its subtree is
  # a read-only materialization of that repository (or the `source_path`
  # subtree of it) at `ref`, kept there by FolderGitSyncer. The skills
  # inside it are found by the sync, not declared, and carry no source of their
  # own. A skill folder that is itself the mirror — a single-skill repository —
  # is the special case where the mirror and the skill are one folder.
  def mirror?
    git_sourced?
  end

  # The mirror this folder belongs to — itself if it is one, otherwise the
  # nearest enclosing mirror — or nil for a folder the person authors.
  # Mirrors cannot nest, so there is only ever one answer, and it is the single
  # way to ask "is this under git".
  def enclosing_mirror
    self_and_ancestors.find(&:mirror?)
  end

  def in_mirror? = enclosing_mirror.present?

  # Mirrors under this folder, at any depth. Used to refuse making a folder a
  # mirror when one already lives inside it, and to refuse moving it under one.
  # Matched on the stored path, not the computed one: during a move `path` has
  # already been rewritten to where the folder is going, while its descendants
  # still sit under where it came from.
  def descendant_mirrors
    prefix = persisted? ? (path_in_database || path) : path
    return self.class.none if prefix.blank?

    self.class.mirrors.where(library_id: library_id).under_path(prefix)
  end

  # Whether this folder's own row is the repository's.
  #
  # The row is the person's at any mirror root, and the repository's everywhere
  # below it. The person made that folder and pointed it at a repository: its
  # name, its place and its license are facts about the row, and changing them
  # writes nothing the sync writes. Under the root the repository owns the rows
  # outright, and a change there is overwritten by the next sync.
  #
  # A skill that is itself the mirror is no exception. Its name is not its
  # manifest's: the manifest's name is forced FROM the folder's on every sync
  # (SkillDiscovery.skill_md_canonicalizer), so a rename converges instead of
  # fighting, and the row keeps its name and its license like any mirror root.
  #
  # Two more questions sit beside this one, and they are what keeps the
  # repository's own bytes safe. What LANDS in a folder is #contents_mirrored?,
  # which every mirror root answers the other way — so the manifest, being a
  # file in the skill, is still upstream's (SkillManager#update!). Whether the
  # folder can be REMOVED is #removable_locally?, which every mirror root
  # answers yes. Every write path — the editor, MCP, a rollback, any surface a
  # host adds — asks one of the three through MirrorReadOnly; the sync itself bypasses them.
  def local_edits_forbidden?
    in_mirror? && !mirror?
  end

  # Whether archiving this folder is a local act rather than an edit to the
  # repository's tree: anywhere outside a mirror, and at a mirror's own root,
  # skill or not — archiving the root takes the whole mirror out of the sync's
  # reach, which is what removing a mirror means. Inside a mirror it is the
  # one edit the sync cannot undo (see #archive!).
  def removable_locally?
    !in_mirror? || mirror?
  end

  # Whether what lands in this folder belongs to the repository: true for a
  # mirror and everything under it. A new file or folder here would be
  # deleted by the next sync, so nothing local is created in it — the mirror
  # root included, even though the root's own row is the person's.
  def contents_mirrored?
    in_mirror?
  end

  # Whether the host writes changes under this folder's mirror to its
  # repository (MirrorReadOnly.written_back?), false outside a mirror. The
  # three questions above stay facts about the tree either way, and
  # MirrorReadOnly lets a write past them only through the host's writer;
  # this is what a surface offers.
  def mirror_written_back?
    MirrorReadOnly.written_back?(enclosing_mirror)
  end

  # The same fact as the UI says it. "Read-only" is the one word every surface
  # uses for a mirrored thing — the tree, the dashboard, the path bar, the
  # options menu — so they all ask this rather than each deciding from
  # `source` or `mirror?` what to call it. A mirror whose changes are written
  # to its repository is not read-only.
  def read_only?
    local_edits_forbidden? && !mirror_written_back?
  end

  # Whether nothing can be made in this folder from here: #contents_mirrored?,
  # as a surface offers it.
  def contents_read_only?
    contents_mirrored? && !mirror_written_back?
  end

  # Whole-skill version ledger head, or nil for a skill nothing has recorded yet.
  def current_skill_version
    skill_versions.order(version_number: :desc).first
  end

  # A license inherits from the nearest enclosing folder that sets one; the
  # library has none, so that chain ends nil.
  def effective_license
    license_source&.license
  end

  # The folder whose license this one is under — itself when it sets one, or
  # the nearest ancestor that does. Nil when nothing above sets a license.
  # This is what a page names when it shows an inherited value, so the person
  # can see where "MIT" is coming from rather than assuming it is the row's.
  def license_source
    self_and_ancestors.find { |folder| folder.license.present? }
  end

  # Archiving a folder archives everything under it. The tree reaches a child
  # only through its parent, so hiding the parent is enough for the sidebar —
  # but not for anything that queries content_items directly (the dashboard,
  # search, the indexes), all of which would keep finding live rows in a
  # folder that is gone. So the subtree is archived row by row, in bulk, the way
  # a rename rewrites paths: one UPDATE over descendant folders, one over their
  # items, one over each index table. Reversible: the rows stay put.
  # Refused inside a mirror unless the sync itself is doing it. Archiving is
  # the one local change a sync cannot undo: both entry points scope to
  # `Folder.active`, so an archived folder is invisible to the job that would
  # restore it, and a nested skill comes back under a NEW folder id — leaving
  # every requirement row that keyed the old one pointing at a folder nobody
  # will ever un-archive. The mirror's own root is the exception, by the same
  # fact: archiving it takes the whole mirror out of the sync's reach, which
  # is what removing a mirror means.
  #
  # The guard is here rather than only in FolderManager because a host's own
  # surface may write the model directly, and a rule enforced one layer above
  # the one that can be reached is not enforced. Every folder and skill
  # removal comes through here, so the role is asked here, beside the mirror
  # rule (RoleGuard).
  #
  # Inside a mirror the host writes back, archiving is a change to its
  # repository like any other, made through the host's writer
  # (MirrorReadOnly.write), which reads `source:`, `attribution:` and
  # `message:`. The first two are also what the library's activity says of
  # the archive (LibraryEvent), one row for the folder and all it held.
  def archive!(from_git_sync: false, user: nil, source: nil, attribution: nil, message: nil)
    MirrorReadOnly.write(of: self, user: user, source: source, attribution: attribution, message: message,
      from_git_sync: from_git_sync) do
      transaction do
        # Held and read again before anything is asked of it: a folder moved
        # since it was loaded is archived only by someone who may archive it
        # where it is now, and of two requests archiving it at once the
        # second finds it archived and records nothing.
        lock!(VersionGuard::LOCK)
        RoleGuard.authorize!(library, :archive, actor: user, record: self) unless from_git_sync
        MirrorReadOnly.assert_removable!(self, from_git_sync: from_git_sync)

        update!(is_archived: true)
        if saved_change_to_is_archived? && !from_git_sync
          LibraryEvent.record!("archived", self, user: user, source: source, attribution: attribution)
        end
        archive_descendants
      end
    end
  end

  # A skill folder interpreted as a skill (SKILL.md manifest + support files).
  def to_facade
    raise ArgumentError, "not a skill folder: #{id}" unless skill?
    Skill.facade_from(self)
  end

  private

  # Single-record half of what archive_descendants does in bulk: the rows that
  # name this folder as a skill go, and its index row is marked archived.
  def cleanup_requirements_on_archive
    SubtreeArchiver.cleanup!(folder_ids: [id])
  end

  def compute_path
    self.path = [parent&.path, name].compact.join("/")
  end

  def stamp_archived_at
    self.archived_at = is_archived? ? Time.current : nil
  end

  # The bulk counterpart of rewrite_descendant_paths for is_archived. The
  # cleanup is deliberately not filtered by .active, so an already-archived
  # branch is simply cleaned again rather than missed; the same substring
  # match picks the subtree. update_all skips callbacks, so the requirement
  # and index cleanup the callbacks would have done is handed to
  # SubtreeArchiver — the same code the callbacks themselves call.
  #
  # The flag and its moment are written only on the rows still live: what
  # was archived before this keeps the moment it was archived at, which is
  # what tells a later restore that it was already gone (FolderRestorer).
  def archive_descendants
    like = "#{self.class.sanitize_sql_like(path)}/%"
    descendant_folders = self.class.where(library_id: library_id).where("path LIKE ?", like)
    folder_ids = [id] + descendant_folders.pluck(:id)

    descendant_folders.active.update_all(is_archived: true, archived_at: archived_at)
    items = ContentItem.where(folder_id: folder_ids)
    items.active.update_all(is_archived: true, archived_at: archived_at)

    SubtreeArchiver.cleanup!(folder_ids: folder_ids, content_item_ids: items.pluck(:id))
  end

  # Every table that keeps a copy of a path. A content item has none — its path
  # is computed (folder.path + name) — but the index rows do, so that a listing
  # can link to a file without loading it.
  PATH_INDEXES = [NoteIndex, PromptIndex, AttachmentIndex, SkillIndex].freeze

  # One UPDATE over descendant folder rows, and one over each index table.
  #
  # The index copies are the easy ones to miss, and missing them turns every
  # link under a renamed folder into a 404: the files move with their folder,
  # while every listing, dashboard row and search result still points at where
  # they were. The copies are derived from exactly this
  # string, so rewriting them is the same substring swap and not a reindex.
  #
  # It lives here rather than in FolderManager because a folder's path changes
  # by more routes than one: a rename, a move, a mirror sync.
  # Whichever of them ran, the path moved through this callback.
  #
  # The rows are picked by ancestry and the old prefix together. A path is
  # unique among live folders only: an archived folder and the live one that
  # has taken its name since share a prefix, and renaming either must leave
  # the other's subtree where it is.
  def rewrite_descendant_paths
    old_path, new_path = saved_change_to_path
    return if old_path.blank?

    like = "#{self.class.sanitize_sql_like(old_path)}/%"
    rewrite = ["path = ? || substr(path, ?)", new_path, old_path.length + 1]
    below = descendant_ids

    self.class
      .where(id: below)
      .where("path LIKE ?", like)
      .update_all(rewrite)

    PATH_INDEXES.each do |index|
      # `path = ?` as well as the prefix: a skill's own index row is the folder
      # that just moved, not something below it. Every index row names the
      # folder it is filed under (a skill's, the skill itself).
      index.where(library_id: library_id, folder_id: [id, *below])
        .where("path = ? OR path LIKE ?", old_path, like)
        .update_all(rewrite)
    end
  end

  # The id of every folder under this one, at any depth, archived or not,
  # walked by parent rather than read off the cached paths.
  def descendant_ids
    self.class.connection.select_values(self.class.sanitize_sql([<<~SQL.squish, id]))
      WITH RECURSIVE below AS (
        SELECT id FROM folders WHERE parent_id = ?
        UNION ALL
        SELECT folders.id FROM folders JOIN below ON folders.parent_id = below.id
      )
      SELECT id FROM below
    SQL
  end

  # The counterpart to GitSource#mirrors_do_not_nest for the other direction:
  # a folder that is a mirror, or holds one, cannot be moved under a mirror.
  def mirror_is_not_moved_into_a_mirror
    return if parent.nil? || !(parent_id_changed? || new_record?)
    return unless parent.in_mirror?

    carries_a_mirror = mirror? || (persisted? && descendant_mirrors.exists?)
    return unless carries_a_mirror

    errors.add(:parent, "is inside a mirror; a mirror cannot nest in another mirror")
  end

  def parent_belongs_to_same_library
    return if parent.nil? || parent.library_id == library_id

    errors.add(:parent, "must belong to the same library")
  end

  def parent_is_not_self_or_descendant
    return if parent.nil?

    if parent_id == id || parent.ancestors.any? { |ancestor| ancestor.id == id }
      errors.add(:parent, "cannot be the folder itself or one of its descendants")
    end
  end

  # A skill's name is its identity for every installer and the plugin
  # marketplace, and the AgentSkills spec spells it lowercase kebab-case.
  # SkillManager and FolderManager both normalize before writing; this is what
  # holds when something else sets `kind` directly.
  def skill_name_is_kebab_case
    return if name.blank? || name.match?(SkillMd::NAME_FORMAT)

    errors.add(:name, "must be lowercase kebab-case for a skill (got '#{name}')")
  end

  # The DB unique indexes are the backstop for folder-vs-folder collisions;
  # this validation adds friendly errors and covers the cross-table case
  # (a folder and a content item cannot share a name within one parent).
  def name_is_free_among_siblings
    return if name.blank?

    sibling_folders = self.class.active.where(library_id: library_id, parent_id: parent_id).where.not(id: id)
    sibling_items = ContentItem.active.where(library_id: library_id, folder_id: parent_id)

    if sibling_folders.where("lower(name) = ?", name.downcase).exists?
      errors.add(:name, "is already taken by a folder here")
    elsif sibling_items.where("lower(name) = ?", name.downcase).exists?
      errors.add(:name, "is already taken by a file here")
    end
  end

  # Host additions. Last, so they sit above the defaults
  # declared here.
  ActiveSupport.run_load_hooks(:folder, self)
end
