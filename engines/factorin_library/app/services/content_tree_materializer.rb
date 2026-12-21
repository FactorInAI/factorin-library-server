# frozen_string_literal: true

# Makes a folder's subtree match a directory on disk: files that are new are
# created, files whose bytes changed get a new version, and — when `prune:` is
# on, which it is by default — files that are gone are destroyed and subfolders
# left empty are pruned. The mirror sync, the skill upload and the folder upload
# all write through here, so a file is typed one way everywhere —
# markdown becomes a note, anything else an attachment
# (ContentItem::MARKDOWN_EXTENSIONS).
#
# `prune: false` is the additive mode: the directory is something to add to the
# folder, not the truth about it. A mirror prunes, because the repository is
# the truth; an upload does not, because dropping one file into a folder of
# fifty must not empty it. `remove:` names files to destroy all the same, for
# a caller that writes only what changed and knows what is gone; the
# subfolders they leave empty are pruned.
#
# Dotfiles, `.git`, and OS noise (.os_noise?, which SkillImporter skips too)
# are ignored. A file too large for its kind is reported as a row-level error and
# skipped rather than failing the whole tree; so is a name that collides with
# a folder across the one-namespace rule.
#
# `dates:` says when each file was written, where the caller knows
# ({path relative to the directory, as on disk => WrittenAt::Dates}: a
# mirror's git history, the modified times an upload sent): a file created
# takes both, and one rewritten takes the last as its new version's. A row
# that knows no date of its own takes the first whether or not its bytes
# changed, so a tree read again with its history dates what it holds.
# `written_otherwise:` is the Dates a file created or rewritten takes where
# `dates:` names none (the head commit's time, for a mirror's later syncs).
#
# Writes go through the kind services with `from_git_sync: true`, which is the
# one bypass of the mirror's read-only rule. Callers wrap this in their own
# transaction.
class ContentTreeMaterializer
  IGNORED_SEGMENTS = %w[.git node_modules __MACOSX].freeze
  WINDOWS_NOISE_FILES = %w[Thumbs.db ehthumbs.db ehthumbs_vista.db Desktop.ini].freeze

  Result = Struct.new(:created, :updated, :deleted, :errors) do
    def changed? = created.any? || updated.any? || deleted.any?

    def changed_paths = created + updated + deleted
  end

  def self.call(folder:, directory:, source:, user: nil, message: nil, transform: nil, prune: true, remove: [], dates: {}, written_otherwise: nil)
    new(folder: folder, directory: directory, source: source, user: user, message: message, transform: transform,
      prune: prune, remove: remove, dates: dates, written_otherwise: written_otherwise).call
  end

  # message: what every version it writes says it is for; a system write
  # (no user) names itself here, or its history says nothing about it.
  #
  # transform: an optional `->(relative_path, bytes) { bytes }` applied to text
  # files before they are compared and written — the skill importer uses it to
  # canonicalize SKILL.md so a sync of already-canonical content is a no-op.
  def initialize(folder:, directory:, source:, user: nil, message: nil, transform: nil, prune: true, remove: [], dates: {},
    written_otherwise: nil)
    @folder = folder
    @directory = directory
    @source = source
    @message = message
    @user = user
    @transform = transform
    @prune = prune
    @remove = remove
    @dates_on_disk = dates || {}
    @dates = {}
    @written_otherwise = written_otherwise
    @result = Result.new(created: [], updated: [], deleted: [], errors: {})
    @holding_tombstones = Set.new
  end

  def call
    incoming = resolve_stored_paths(read_tree(@directory))
    existing = collect_items(@folder)

    incoming.each do |path, bytes|
      item = existing.delete(path)
      next if item.nil? && tombstoned?(path)
      # A savepoint per file, so one refused part way through its write (an
      # attachment too large) leaves nothing behind while the others land.
      ActiveRecord::Base.transaction(requires_new: true) { write!(path, bytes, item) }
    rescue ActiveRecord::RecordInvalid, ArgumentError, AttachmentManager::TooLargeError => e
      @result.errors[path] = e.message
      set_aside!(path, item) if item
    end

    gone = @prune ? existing : existing.slice(*@remove)
    return @result if gone.empty? && !@prune

    gone.each do |path, item|
      ContentItem.kind_class(item.kind, :manager_class).destroy!(item_id: item.id, from_git_sync: true)
      @result.deleted << path
    end

    prune_empty_subfolders!(@folder)
    @result
  end

  # Whether a name should be skipped anywhere in a tree: dotfiles, the
  # directories that are never content, and Windows/macOS droppings.
  def self.os_noise?(name)
    segments = name.to_s.delete_suffix("/").split("/")
    segments.any? { |s| s.start_with?(".") || IGNORED_SEGMENTS.include?(s) } ||
      WINDOWS_NOISE_FILES.include?(segments.last)
  end

  private

  def write!(path, bytes, item)
    segments = path.split("/")
    filename = segments.pop
    markdown = ContentItem.markdown_name?(filename)
    # A note is text: bytes read from disk are binary, and a body that stays
    # binary cannot be stored as JSON once it holds a character past ASCII.
    bytes = TextBytes.decode(bytes) || raise(ArgumentError, "is not UTF-8 text") if markdown
    bytes = @transform.call(path, bytes) if @transform && markdown

    written = @dates[path]
    # A fact about the row rather than a change to it, as WrittenAt.project!
    # records one.
    item.update_columns(written_at: written.first) if item && item.written_at.nil? && written&.first
    written ||= @written_otherwise
    if item.nil?
      target = ensure_subfolder!(@folder, segments)
      create!(target, filename, bytes, markdown, written)
      @result.created << path
    elsif markdown
      # A note is stored canonicalized (one trailing newline); compare against
      # what a save would store so an unchanged file is not a new version.
      # Compared as the file the item projects (ContentBytes), since a write
      # made here may keep the frontmatter beside the body, and the same
      # bytes coming back from the repository are no change.
      if item.kind != "attachment" && ContentBytes.render(kind: item.kind, payload: item.current_payload) == "#{bytes.rstrip}\n"
        return date_unchanged!(item, @dates[path])
      end
      replace!(item, bytes, markdown, written)
      @result.updated << path
    else
      return date_unchanged!(item, @dates[path]) if item.kind == "attachment" && same_bytes?(item, bytes)
      replace!(item, bytes, markdown, written)
      @result.updated << path
    end
  end

  # A file the tree holds unchanged keeps its current version, and that
  # version takes the date the tree knows for its bytes where it has none: a
  # version this source wrote, so nothing written here since is dated by
  # the tree, and one whose frontmatter states no date of its own, which
  # WrittenAt.project! keeps. A fact about the row, recorded in place.
  def date_unchanged!(item, dates)
    version = item.current_version
    return unless dates&.last && version && version.written_at.nil? && version.source == @source
    return if item.kind != "attachment" && WrittenAt.stated_in(item, version.payload)

    version.update_columns(written_at: dates.last)
  end

  # A row whose file in the tree could not be written to it (bytes that are
  # no text, a file grown too large) still holds what the tree held before.
  # Under a mirror the host writes back that is not harmless: the mirror is
  # brought to the tree's commit all the same, so a change made to the row
  # would be checked against that commit and replace a file nobody here has
  # read. The row is archived instead, with its history: the path then
  # holds nothing here, and a new file at it is refused as one the tree
  # already has. A file the tree later holds readably arrives as a new row.
  # Elsewhere the row is left as it was, and nothing can be written to it.
  def set_aside!(path, item)
    return unless @folder.mirror_written_back?

    row = ContentItem.active.find_by(id: item.id) or return
    row.update!(is_archived: true)
    ContentItem.kind_class(row.kind, :indexer_class).apply!(row)
    @result.deleted << path
  end

  def create!(target, filename, bytes, markdown, written)
    if markdown
      NoteManager.create!(
        library: @folder.library, folder: target, name: filename, user: @user,
        body: bytes, source: @source, message: @message, broadcast: false, from_git_sync: true, written: written
      )
    else
      AttachmentManager.create!(
        library: @folder.library, folder: target, name: filename, user: @user,
        io: StringIO.new(bytes), byte_size: bytes.bytesize,
        source: @source, message: @message, broadcast: false, from_git_sync: true, written: written
      )
    end
  end

  # A file that changed kind between syncs (README.txt renamed to README.md is
  # a different path, but a note that used to be an attachment can only happen
  # by hand) is recreated rather than coerced.
  def replace!(item, bytes, markdown, written)
    wanted_kind = markdown ? "note" : "attachment"
    if item.kind == "attachment" && markdown || item.kind != "attachment" && !markdown
      target = item.folder
      ContentItem.kind_class(item.kind, :manager_class).destroy!(item_id: item.id, from_git_sync: true)
      return create!(target, item.name, bytes, markdown, written)
    end

    service = ContentItem.kind_class(item.kind, :manager_class)
    # The bytes are the whole file, frontmatter included, so they replace any
    # frontmatter an earlier write split off beside the body.
    args = (wanted_kind == "note") ? {body: bytes, user_frontmatter: {}} :
      {io: StringIO.new(bytes), byte_size: bytes.bytesize}
    service.update!(item_id: item.id, user: @user, source: @source, message: @message, from_git_sync: true,
      written: written, **args)
  end

  # An attachment's payload is a pointer, not the bytes, so the comparison is
  # against what the pointer records under "file". An inline or locally stored
  # file's etag is a SHA-256 of its content and compares exactly; an S3 etag is
  # the store's own and is not a content hash, so those compare by size alone
  # and a same-size swap upstream is missed until the size moves.
  #
  # Not under a mirror whose changes go to its repository: a write there is
  # checked against the commit the library last read, so a file the library
  # holds other bytes for than that commit does would be written over
  # unseen. There the stored bytes are read and compared, unless the store's
  # etag is the MD5 of the incoming ones, which settles it without a read.
  def same_bytes?(item, bytes)
    file = item.current_payload["file"] || {}
    return false unless file["byte_size"].to_i == bytes.bytesize

    etag = file["etag"].to_s
    return etag == Digest::SHA256.hexdigest(bytes) if etag.match?(/\A\h{64}\z/)
    return true unless @folder.mirror_written_back?
    return true if etag.delete('"') == Digest::MD5.hexdigest(bytes)

    ContentBytes.render(kind: item.kind, payload: item.current_payload).b == bytes.b
  rescue FactorinLibrary::Storage::Error
    # Bytes that cannot be read are not known to be the same.
    false
  end

  # {relative_path => bytes} for every file under directory, noise skipped.
  # SKILL.md is normalized to that exact spelling wherever it appears, and
  # each file's dates (@dates) are kept under the path it is read as.
  def read_tree(directory)
    tree = {}
    Dir.glob(File.join(directory, "**", "*"), File::FNM_DOTMATCH).sort.each do |full|
      next if File.directory?(full)
      rel = Pathname.new(full).relative_path_from(Pathname.new(directory)).to_s
      next if self.class.os_noise?(rel)

      *dirs, base = rel.split("/")
      base = "SKILL.md" if base.match?(/\Askill\.md\z/i)
      path = [*dirs, base].join("/")
      tree[path] = File.binread(full)
      @dates[path] = @dates_on_disk[rel] if @dates_on_disk[rel]
    end
    tree
  end

  # Every incoming path under the name the folder it names actually has.
  #
  # Becoming a skill renames a folder: kebab-case is the AgentSkills name format,
  # so FolderManager.convert_to_skill! turns "My Skill" into "my-skill". The
  # directory on disk keeps its own spelling, and a path built from that spelling
  # names nothing here — so the file would look new, a second folder would be
  # created for it, and the converted folder, holding a file this tree no longer
  # claims, would be pruned, on every sync of a repository that never changed.
  #
  # A folder is found by the name the path spells, or failing that by the
  # kebab-case name it would have been renamed to. Outside a mirror the second
  # only counts where the folder is in fact a skill, since that is the only place
  # the rename can have come from; under a mirror there is nothing local to
  # confuse it with, so either spelling names the repository's folder.
  def resolve_stored_paths(incoming)
    @spelled = incoming_directories(incoming)
    @stored_children = {}
    stored = incoming.keys.to_h { |path| [path, stored_path(path)] }
    @dates = @dates.transform_keys { stored[it] || it }
    incoming.transform_keys(stored)
  end

  # Every directory the tree on disk spells, downcased, so a rename is never
  # applied to a name the tree claims for itself.
  def incoming_directories(incoming)
    incoming.each_key.with_object(Set.new) do |path, set|
      segments = path.downcase.split("/")[0..-2]
      segments.each_index { |i| set << segments[0..i].join("/") }
    end
  end

  def stored_path(path)
    *dirs, base = path.split("/")
    node = @folder
    under = []
    dirs = dirs.map do |segment|
      node = stored_child(node, segment, under: under)
      under << segment.downcase
      node&.name || segment
    end
    [*dirs, base].join("/")
  end

  # Once a segment names nothing, everything below it is new and keeps its own
  # spelling, which is why a nil node answers nil rather than asking.
  def stored_child(node, segment, under:)
    return nil unless node

    @stored_children[[node.id, segment.downcase]] ||= begin
      children = node.children.active
      children.where("lower(name) = ?", segment.downcase).first ||
        renamed_child(children, segment, under: under)
    end
  end

  def renamed_child(children, segment, under:)
    kebab = SkillMd.normalize_name(segment)
    return nil if kebab.blank? || kebab == segment.downcase
    # A tree holding both the name a folder had and the name it was renamed to
    # means both: that folder is the other path's, and this one is new.
    return nil if @spelled.include?([*under, kebab].join("/"))

    candidates = @folder.contents_mirrored? ? children : children.skills
    candidates.where("lower(name) = ?", kebab).first
  end

  def ensure_subfolder!(root, segments)
    segments.reduce(root) do |node, segment|
      node.children.active.where("lower(name) = ?", segment.downcase).first ||
        Folder.create!(library: root.library, parent: node, name: segment)
    end
  end

  # Under a mirror an archived row is a tombstone, and its path stays empty.
  # Archiving there is refused (MirrorReadOnly), so one exists only because
  # somebody meant it past that guard, and every lookup above sees active rows
  # only: without this the path would be re-created beside it with a new id,
  # which is how an archived skill would come back on the next sync. The skip
  # is reported as a row error so the sync's log says which paths it held back.
  # The folders above a tombstone are kept, too: with nothing active left in
  # them they would be pruned, and destroying them destroys the tombstone. An
  # upload is not a mirror, and re-adding a file archived there is a new file.
  #
  # Not under a mirror the host writes back: archiving there is an ordinary
  # change, made in the repository too, and a file the repository holds
  # again at that path is a new file.
  def tombstoned?(path)
    return false unless tombstones?

    *dirs, base = path.split("/")
    node = @folder
    walked = []
    dirs.each do |segment|
      child = node.children.active.find_by("lower(name) = ?", segment.downcase)
      return tombstone!(path, walked) if child.nil? && node.children.archived.exists?(["lower(name) = ?", segment.downcase])
      return false if child.nil?

      walked << child.id
      node = child
    end
    node.content_items.archived.exists?(["lower(name) = ?", base.downcase]) && tombstone!(path, walked)
  end

  # Whether an archived row here holds its path against the tree.
  def tombstones? = @folder.contents_mirrored? && !@folder.mirror_written_back?

  def tombstone!(path, walked)
    @holding_tombstones.merge(walked)
    @result.errors[path] = "archived here, so not re-created"
    true
  end

  # Map of subtree-relative path => ContentItem for every item under folder.
  # Ordered rather than read off the association, so a second materialization
  # of the same folder object sees the rows the first one wrote.
  def collect_items(folder, prefix = "")
    result = {}
    folder.content_items.active.order(:name).each { |item| result["#{prefix}#{item.name}"] = item }
    folder.children.active.order(:name).each do |child|
      result.merge!(collect_items(child, "#{prefix}#{child.name}/"))
    end
    result
  end

  # Runs after the deletions, so both counts have to be read again: the
  # association still holds the rows the sync just destroyed.
  #
  # A folder with nothing active left in it may still hold archived rows:
  # a file somebody archived, whose folder the tree then stopped naming.
  # Destroying the folder would destroy them and every version they have,
  # so it is archived with them instead, as a skill's emptied folder is
  # (SkillFileManager), and its path is free for the tree to name again.
  # Whether or not an archived row holds its path here (#tombstones?): the
  # folders above one the tree still names are kept as they are, above, and
  # this is a folder the tree names no more.
  def prune_empty_subfolders!(folder)
    folder.children.active.reload.each do |child|
      prune_empty_subfolders!(child)
      next if @holding_tombstones.include?(child.id)
      next unless child.content_items.active.reload.empty? && child.children.active.reload.empty?

      holds_archived = child.content_items.exists? || child.children.exists?
      holds_archived ? child.update!(is_archived: true) : child.destroy!
    end
  end
end
