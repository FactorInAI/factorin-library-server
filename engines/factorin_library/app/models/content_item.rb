class ContentItem < ApplicationRecord
  include NameScopes

  self.implicit_order_column = "created_at"

  belongs_to :library
  # nil folder = the library's root.
  belongs_to :folder, optional: true

  # A file leaving a skill — destroyed, archived, or moved out — changes the
  # skill's tree as surely as an edit does. Moves into a skill are covered too:
  # the folder that changed is both the old and the new one.
  after_commit :enqueue_skill_versions_for_tree_change, on: [:update, :destroy]

  has_many :content_versions, dependent: :destroy
  has_many :copies_as_origin, class_name: "ContentVersion",
    foreign_key: :origin_content_item_id, dependent: :nullify

  # A prompt's requirements, projected from its declaration (ContentRequirement).
  has_many :content_requirements, as: :content, dependent: :delete_all
  has_many :required_skills, through: :content_requirements, source: :requirement, source_type: "Folder"

  # The links its body writes, and the links to it (ContentLink, projected by
  # LinkProjector), and what a ranked search reads of it (ContentSearchDocument).
  has_many :outgoing_links, class_name: "ContentLink", foreign_key: :source_id, inverse_of: :source_item, dependent: :delete_all
  has_many :incoming_links, class_name: "ContentLink", foreign_key: :target_item_id, inverse_of: :target_item
  has_one :search_document, class_name: "ContentSearchDocument", dependent: :delete

  after_update :cleanup_requirements_on_archive, if: -> { saved_change_to_is_archived? && is_archived? }

  alias_method :versions, :content_versions

  # Per-kind metadata — extension, the classes playing each role, icon and
  # badge — lives in ContentKind (app/domain/content_kind.rb), the single
  # source of truth. Everything here that varies by kind reads it from there.
  #
  # UI fields (label/label_plural) are surfaced through kind_label so the lookup
  # passes through I18n instead of a raw .titleize/string literal at the call
  # site. `kind_label` looks up "factorin_library.content_item.kinds.#{kind}.label[_plural]" in
  # the engine's config/locales/factorin_library.en.yml, falling back to `kind.titleize` /
  # `kind.pluralize.titleize` when the key is missing — which is also why English
  # locale files can be omitted in test contexts without changing the output. A
  # new kind needs its display strings added in two places: ContentKind plus
  # the locale file. There is no per-library terminology override;
  # the natural extension point is a custom I18n backend (chained ahead of the
  # standard file backend) that checks library settings before delegating, since every call already goes through I18n.t via kind_label.
  KINDS = ContentKind::NAMES

  # The extensions that make a file a *note*. Everything else in the library is
  # an attachment — markdown creates a note, anything else creates an
  # attachment — and it is the only rule, so every write path reads it from
  # here rather than each keeping a list.
  MARKDOWN_EXTENSIONS = %w[.md .markdown].freeze

  def self.markdown_name?(name)
    MARKDOWN_EXTENSIONS.include?(File.extname(name.to_s).downcase)
  end

  # Why a filename typed into the skill editor is refused, or nil. An
  # editor-input rule rather than a validation on the row: an import or a git
  # sync legitimately stores a `LICENSE` or a name with a space, and the file
  # form is the one place offering a person a blank to type a new name into.
  SKILL_FILE_NAME_FORMAT = /\A[a-zA-Z0-9][a-zA-Z0-9._-]*\.[a-zA-Z0-9]+\z/
  SKILL_FILE_NAME_MAX_LENGTH = 100

  def self.skill_file_name_error(filename)
    return "Filename is required" if filename.blank?
    return "Filename must be #{SKILL_FILE_NAME_MAX_LENGTH} characters or fewer" if filename.length > SKILL_FILE_NAME_MAX_LENGTH
    unless filename.match?(SKILL_FILE_NAME_FORMAT)
      return "Invalid filename: letters, numbers, hyphens, underscores, and dots allowed. Must start with a letter/number and include a file extension."
    end
    return "Consecutive dots are not allowed" if filename.include?("..")
    "Consecutive hyphens are not allowed" if filename.include?("--")
  end

  # A name is treated as already carrying an extension when it ends in a dot
  # and a short alphanumeric run. Only names with none get one added: a skill's
  # support files are content items of kind "note" whatever they actually are
  # — SkillFileManager stores scripts/analyze.py that way — so appending to every
  # note would rename them analyze.py.md and break the skill.
  HAS_EXTENSION = /\.[A-Za-z0-9]{1,10}\z/

  # A name is one path segment, so it may not contain the separator or the
  # characters that break URL routing and filesystem representation.
  FORBIDDEN_NAME_CHARS = Folder::FORBIDDEN_NAME_CHARS
  FORBIDDEN_NAME_MESSAGE = "may not contain '/', '\\', or ':'"

  # Runs before validation so name_is_free_among_siblings compares the name the
  # row will actually have, not the one that was typed.
  before_validation :apply_kind_extension
  # When the file was archived, kept beside the flag by whatever sets it: a
  # folder put back to a point in time reads it (FolderRestorer).
  before_save :stamp_archived_at, if: :will_save_change_to_is_archived?

  validates :kind, presence: true, inclusion: {in: KINDS}
  validates :name, presence: true
  validates :name, format: {without: FORBIDDEN_NAME_CHARS, message: FORBIDDEN_NAME_MESSAGE},
    if: -> { name.present? }
  validates :name, format: {without: /\A\./, message: "may not start with '.'"},
    if: -> { name.present? }
  validate :folder_belongs_to_same_library
  validate :markdown_is_never_an_attachment
  validate :name_is_free_among_siblings

  scope :git_backed, -> { joins(:git_source).where.not(git_sources: {source: "local"}) }

  # No default scope: archive and restore code needs the raw rows, and
  # `unscoped` would have dropped every other condition in the chain with it.
  # Anything that feeds a listing opts in with .active.
  scope :active, -> { where(is_archived: false) }
  scope :archived, -> { where(is_archived: true) }

  # ── Class helpers ────────────────────────────────────────────────────────

  # The ContentKind for a kind string; raises for one that does not exist.
  def self.config_for(kind)
    ContentKind[kind]
  end

  # The class a kind delegates one role to: facade, index, indexer or manager.
  # `kind` is a lookup key, and an unrecognized one raises before anything
  # resolves, so the only names this can constantize are ContentKind's own.
  def self.kind_class(kind, role)
    ContentKind[kind].class_for(role)
  end

  # The name a kind's file ends up with — what apply_kind_extension will store,
  # available before there is a row, so a form can show the filename somebody
  # is about to create rather than the fragment they typed.
  def self.filename_for(kind, name)
    extension = KINDS.include?(kind.to_s) ? extension_for(kind.to_s) : nil
    stripped = name.to_s.strip
    return stripped if extension.blank? || stripped.blank? || stripped.match?(HAS_EXTENSION)
    "#{stripped}#{extension}"
  end

  # A name free among the files and folders in one folder (nil for the
  # library root), made from `name` and a word saying what the new file is:
  # "Tides (restored).md", then "Tides (restored 2).md". For a file that
  # comes to sit beside one holding its name: a copy kept beside the
  # original, or a file brought back where its name has since been taken.
  #
  # hyphenated: the shape a skill's file takes, whose name the skill editor
  # holds to letters, numbers, dots and hyphens (SKILL_FILE_NAME_FORMAT):
  # "notes-copy.md", then "notes-copy-2.md".
  def self.sibling_name(library:, folder_id:, name:, label:, hyphenated: false)
    extension = name.to_s[HAS_EXTENSION].to_s
    base = name.to_s.delete_suffix(extension)
    label = label.to_s.gsub(FORBIDDEN_NAME_CHARS, "").strip
    taken = (
      active.where(library_id: library.id, folder_id: folder_id).pluck(:name) +
      Folder.active.where(library_id: library.id, parent_id: folder_id).pluck(:name)
    ).to_set(&:downcase)

    (1..).each do |attempt|
      words = [label, (attempt if attempt > 1)].compact
      candidate = hyphenated ? "#{[base, *words].join("-")}#{extension}" : "#{base} (#{words.join(" ")})#{extension}"
      return candidate unless taken.include?(candidate.downcase)
    end
  end

  # The icon this kind wears, drawn from the status sprite — or nil for a kind whose own file type is the
  # more useful signal.
  def self.sprite_icon_for(kind)
    return nil unless ContentKind.known?(kind)
    ContentKind[kind].sprite_icon
  end

  # The word beside the filename that says what this kind is, or nil for the
  # kind that needs no qualifier.
  def self.badge_for(kind)
    return nil unless ContentKind.known?(kind)
    ContentKind[kind].badge
  end

  # The extension a kind's files carry, or nil for a kind that has no opinion.
  # A note and a prompt are markdown, so their names end in .md whether or not
  # the person typed it — `name` is the filename on every surface that writes
  # files out, and a note without .md is not a note to any markdown tool.
  def self.extension_for(kind)
    ContentKind[kind].extension
  end

  # Where a kind's words live in the locale.
  KIND_SCOPE = "factorin_library.content_item"

  # Human-readable label for a kind, routed through I18n so the lookup chain
  # can be extended for per-language or per-tenant overrides without touching
  # call sites. Falls back to kind.titleize.
  def self.kind_label(kind, plural: false)
    sub_key = plural ? :label_plural : :label
    I18n.t(
      "kinds.#{kind}.#{sub_key}", scope: KIND_SCOPE,
      default: plural ? kind.to_s.pluralize.titleize : kind.to_s.titleize
    )
  end

  # The name a path bar shows for one of this kind that does not exist yet:
  # "Untitled note.md", "untitled-skill". A word a person can read, not a
  # glob — the bar is telling them where the thing will land and what it will
  # be, and "*" tells a non-developer neither. From the locale, so it follows
  # the kind's label; the fallback builds the same shape from label and
  # extension for a kind the locale does not name.
  def self.untitled_name(kind)
    I18n.t(
      "kinds.#{kind}.untitled", scope: KIND_SCOPE,
      default: "Untitled #{kind_label(kind).downcase}#{extension_for(kind.to_s) if KINDS.include?(kind.to_s)}"
    )
  end

  # Resolve a library-root-relative path to an item: the leading segments name a
  # folder (by cached path), the last one the item. Case-insensitive, matching
  # the unique indexes. Returns nil when either half is missing.
  def self.find_by_path(library, path, kind: nil)
    folder_path, _, name = path.to_s.rpartition("/")
    return nil if name.empty?

    folder_id = nil
    unless folder_path.empty?
      folder = Folder.active.where(library_id: library.id).find_by("lower(path) = ?", folder_path.downcase)
      return nil unless folder
      folder_id = folder.id
    end

    scope = active.where(library_id: library.id, folder_id: folder_id).where("lower(name) = ?", name.downcase)
    scope = scope.where(kind: kind) if kind
    scope.first
  end

  # ── Instance methods ─────────────────────────────────────────────────────

  # Library-root-relative path: the enclosing folder's cached path plus this
  # item's name. Computed, never stored — a folder rename touches folder rows
  # only.
  def path
    [folder&.path, name].compact.join("/")
  end

  # The item read as its kind: as it stands, or as one of its versions.
  def to_facade(version: nil)
    kind_class(:facade_class).facade_from(self, version: version)
  end

  def index
    kind_class(:index_class).find_by(content_item: self)
  end

  # What the file browser draws for this item's AI state, denormalized onto the
  # index rows by each indexer. nil when there is nothing to say: no model
  # wrote the current version, or a person has accepted what it wrote
  # (ContentVersion#awaiting_acceptance?).
  def ai_status
    version = current_version
    awaiting_status(version) if version&.awaiting_acceptance?
  end

  # The status of a version awaiting acceptance. A host whose AI writers have
  # an outcome to carry prepends to this through the :content_item hook, so a
  # file a writer changed on its way to failing can read differently.
  def awaiting_status(_version) = "unaccepted"

  def rebuild_index!
    kind_class(:indexer_class).apply!(self)
  end

  def current_version
    content_versions.order(version_number: :desc).first
  end

  # When the file was first written: the time something outside the library
  # knew (WrittenAt), else when it arrived here.
  def written_on = written_at || created_at

  def current_payload
    current_version&.payload || {}
  end

  def next_version_number
    (content_versions.maximum(:version_number) || 0) + 1
  end

  # A content item is never git-sourced on its own: provenance is a fact about
  # the mirror folder above it, and there is at most one (mirrors do not nest).
  def enclosing_mirror
    folder&.enclosing_mirror
  end

  def in_mirror? = enclosing_mirror.present?

  # When true, every write path must refuse to change this item: the repository
  # owns its bytes and the next sync would overwrite them. The mirror sync is
  # the one writer that bypasses it.
  def local_edits_forbidden?
    in_mirror?
  end

  # See Folder#read_only?: the one word every surface uses for this, and
  # false under a mirror whose changes are written to its repository.
  def read_only?
    local_edits_forbidden? && !MirrorReadOnly.written_back?(enclosing_mirror)
  end

  def rollbackable?
    !read_only?
  end

  # An item never carries a license of its own: it inherits from the nearest
  # enclosing folder that sets one (a mirrored folder's comes from GitHub). The
  # library grants none, so that chain ends nil.
  def effective_license
    folder&.effective_license
  end

  private

  # A note is a markdown file, so its name ends in .md whether or not anyone
  # typed it: `name` is the filename wherever the item is written out, and a
  # note without .md is not a note to any markdown tool.
  #
  # Runs ahead of the kind validation, so filename_for has to tolerate a kind
  # that is missing or nonsense.
  def apply_kind_extension
    self.name = self.class.filename_for(kind, name)
  end

  def stamp_archived_at
    self.archived_at = is_archived? ? Time.current : nil
  end

  # Markdown is a note. Here rather than in the callers — the upload forms,
  # SkillFileManager, MCP, a mirror sync — so it holds for every write path, including ones
  # not written yet.
  def markdown_is_never_an_attachment
    return unless kind == "attachment" && name.present?
    return unless self.class.markdown_name?(name)

    errors.add(:kind, "cannot be attachment for a markdown file — markdown is a note")
  end

  # This item's class for one role — the row's own kind, resolved centrally.
  def kind_class(role)
    self.class.kind_class(kind, role)
  end

  def enqueue_skill_versions_for_tree_change
    folder_ids = [folder_id]
    if destroyed?
      # nothing more: the folder it was in is the one that changed
    elsif saved_change_to_folder_id?
      folder_ids << saved_change_to_folder_id.first
    elsif !saved_change_to_is_archived?
      return
    end

    Folder.where(id: folder_ids.compact).each do |folder|
      skill = folder.enclosing_skill
      RecordSkillVersionJob.perform_later(skill.id, source: "editor") if skill && !skill.in_mirror?
    end
  end

  def cleanup_requirements_on_archive
    SubtreeArchiver.cleanup!(content_item_ids: [id])
  end

  def folder_belongs_to_same_library
    return if folder.nil? || folder.library_id == library_id

    errors.add(:folder, "must belong to the same library")
  end

  # The DB unique index on (library_id, folder_id, lower(name)) is the backstop
  # for item-vs-item collisions; this validation adds friendly errors and
  # covers the cross-table case (an item and a folder cannot share a name
  # within one parent).
  def name_is_free_among_siblings
    return if name.blank? || library_id.blank?
    return unless new_record? || name_changed? || folder_id_changed?

    sibling_items = self.class.active.where(library_id: library_id, folder_id: folder_id).where.not(id: id)
    sibling_folders = Folder.active.where(library_id: library_id, parent_id: folder_id)

    if sibling_items.where("lower(name) = ?", name.downcase).exists?
      errors.add(:name, "is already taken by a file here")
    elsif sibling_folders.where("lower(name) = ?", name.downcase).exists?
      errors.add(:name, "is already taken by a folder here")
    end
  end

  ActiveSupport.run_load_hooks(:content_item, self)
end
