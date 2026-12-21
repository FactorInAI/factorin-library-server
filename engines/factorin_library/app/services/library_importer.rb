# frozen_string_literal: true

require "tmpdir"

# Brings a library's export (LibraryExporter) into a library: how a library
# moves from one server to another, or from a server of one's own to a host
# that does more with it.
#
#   LibraryImporter.call(library: library, archive: upload, user: user)
#
# Everything a person wrote lands at the path it had, as an upload does
# (FolderUploader.add_directory): folders as folders, markdown as notes, the
# rest as attachments, a folder holding SKILL.md as a skill, and each file the
# manifest lists as a prompt turned back into one. Each keeps the dates the
# manifest gives it (WrittenAt), else its ZIP entry's. It is additive: a file
# already at its path gets a new version when its bytes differ, and nothing
# here is removed.
#
# A mirror is not copied. Its repository is the truth about its files, so the
# export holds none of them, and the importer adds each mirror again from the
# manifest's record (its repository, ref and subtree) and syncs it. A host
# that asks for a credential to read a private repository asks for it on the
# new mirror's page, where a sync that could not read the repository says so.
#
# An archive without the manifest is not a library export, and is refused
# whole, since its top directory could be the library or a folder in it.
#
# A library is many folders, so the archive is held to a count of its own
# (MAX_FILES) rather than one folder upload's, and to the same bytes in all.
class LibraryImporter
  class Error < StandardError; end

  MAX_FILES = ENV.fetch("LIBRARY_IMPORT_MAX_FILES", 50_000).to_i

  Result = Struct.new(:created, :updated, :errors, :mirrors) do
    def changed? = created.any? || updated.any? || mirrors.any?

    # What the import did, in one sentence.
    def notice
      return I18n.t("factorin_library.library_import.nothing") unless changed?

      I18n.t("factorin_library.library_import.imported",
        files: I18n.t("factorin_library.library_import.files", count: created.size + updated.size),
        mirrors: I18n.t("factorin_library.library_import.mirrors", count: mirrors.size))
    end

    # What it could not do: three by name and a count for the rest.
    def alert
      return nil if errors.empty?

      shown = errors.first(3).map { |path, message| message.include?(path) ? message : "#{path}: #{message}" }
      more = errors.size - shown.size
      shown.join(" ") + (more.positive? ? " #{I18n.t("factorin_library.library_import.more", count: more)}" : "")
    end
  end

  def self.call(library:, archive:, user:)
    new(library: library, archive: archive, user: user).call
  end

  # archive: the ZIP, as an upload (#read, #path) or its bytes.
  def initialize(library:, archive:, user:)
    @library = library
    @archive = archive
    @user = user
    @result = Result.new(created: [], updated: [], errors: {}, mirrors: [])
    @dates = {}
  end

  def call
    RoleGuard.authorize!(@library, :create, actor: @user, record: nil)
    root, manifest = read_manifest
    mirrors = Array(manifest["mirrors"]).filter_map { |record| mirror_record(record) }
    prompts = Array(manifest["prompts"]).map(&:to_s)

    synced = []
    Dir.mktmpdir("library-import") do |tmpdir|
      staged = {}
      @result.errors.merge!(
        FolderUploader.stage!([{path: "library.zip", file: @archive}], directory: tmpdir, max_files: MAX_FILES,
          dates: staged)
      )
      directory = library_directory(tmpdir, root)
      @dates = FolderUploader.dates_under(staged, root.to_s).merge(manifest_dates(manifest))

      Folder.transaction do
        import_root!(directory) if directory
        convert_prompts!(prompts)
        synced = mirrors.filter_map { |mirror| add_mirror!(mirror) }
      end
    end

    # After the transaction, so the job finds the mirror it is handed.
    synced.each { |folder| SyncFolderJob.perform_later(folder.id) }
    LibraryChanges.tree_changed(library: @library) if @result.changed?
    @result
  end

  private

  # The manifest and the name of the directory it sits in, which is the
  # library's: the archive's one top directory, named for the library's slug
  # where it came from. The name is held to the rules an upload's path is.
  def read_manifest
    require "zip"

    each_entry do |entry|
      next unless entry.file?

      root, name, *deeper = FolderUploader.clean_path(entry.name, fallback: nil, errors: {})&.split("/")
      next unless name == LibraryExporter::MANIFEST && deeper.empty?

      manifest = JSON.parse(entry.get_input_stream.read)
      next unless manifest.is_a?(Hash) && manifest["format"] == LibraryExporter::FORMAT

      return [root, manifest]
    end
    raise Error, I18n.t("factorin_library.library_import.not_an_export")
  rescue JSON::ParserError
    raise Error, I18n.t("factorin_library.library_import.not_an_export")
  end

  # The library's directory among what was staged: the one directory there,
  # read off the disk and never built from a name in the archive, or nil
  # when the export held no file (the manifest is not staged). Anything
  # beside the manifest's own directory is not an export's.
  def library_directory(tmpdir, root)
    children = Dir.children(tmpdir)
    return nil if children.empty?

    directory = File.join(tmpdir, children.first)
    return directory if children == [root] && File.directory?(directory)

    raise Error, I18n.t("factorin_library.library_import.not_an_export")
  end

  def each_entry(&block)
    if @archive.respond_to?(:path) && @archive.path.present?
      Zip::File.open(@archive.path) { |zip| zip.each(&block) }
    else
      bytes = @archive.respond_to?(:read) ? @archive.tap { it.rewind if it.respond_to?(:rewind) }.read : @archive.to_s
      Zip::File.open_buffer(StringIO.new(bytes.b)) { |zip| zip.each(&block) }
    end
  rescue Zip::Error => e
    raise Error, I18n.t("factorin_library.library_import.unreadable", reason: e.message)
  ensure
    @archive.rewind if @archive.respond_to?(:rewind)
  end

  # One mirror's record, its path held to the rules an upload's path is, or
  # nil after saying why not.
  def mirror_record(record)
    return nil unless record.is_a?(Hash)

    path = FolderUploader.clean_path(record["path"], fallback: nil, errors: @result.errors)
    return nil unless path

    {
      path: path,
      repository: record["repository"].to_s,
      ref: record["ref"].presence || "main",
      source_path: record["source_path"].presence,
      auto_sync: record["auto_sync"] == true
    }
  end

  # When each file in the export was written and last changed, as the
  # manifest says, by its path in the library. An entry that does not read
  # as dates is left out.
  def manifest_dates(manifest)
    files = manifest["files"]
    return {} unless files.is_a?(Hash)

    files.each_with_object({}) do |(path, stated), dates|
      next unless stated.is_a?(Hash)

      written = WrittenAt::Dates.new(first: WrittenAt.clean(stated["written"].to_s),
        last: WrittenAt.clean(stated["updated"].to_s))
      dates[path.to_s] = written if written.present?
    end
  end

  # The library's root: a file there is made where it is, and each folder is
  # found or made and filled as an upload fills one.
  def import_root!(directory)
    Dir.children(directory).sort.each do |name|
      full = File.join(directory, name)
      next if ContentTreeMaterializer.os_noise?(name)

      if File.directory?(full)
        import_folder!(name, full)
      else
        import_root_file!(name, full)
      end
    end
  end

  def import_folder!(name, full)
    folder = @library.folders.active.roots.where("lower(name) = ?", name.downcase).first ||
      FolderManager.create!(library: @library, name: name, user: @user, broadcast: false)
    if folder.contents_mirrored?
      return refuse(name, I18n.t("factorin_library.library_import.mirrored_here"))
    end

    FolderUploader.add_directory(folder: folder, directory: full, user: @user, result: @result, prefix: "#{name}/",
      dates: FolderUploader.dates_under(@dates, name))
  rescue ActiveRecord::RecordInvalid => e
    refuse(name, e.message)
  end

  # A file at the library's root, which no folder holds for the materializer
  # to write into. One already there of that name is left as it is.
  def import_root_file!(name, full)
    if @library.content_items.active.where(folder_id: nil).where("lower(name) = ?", name.downcase).exists?
      return refuse(name, I18n.t("factorin_library.library_import.exists"))
    end

    bytes = File.binread(full)
    if ContentItem.markdown_name?(name)
      body = TextBytes.decode(bytes) or return refuse(name, I18n.t("factorin_library.library_import.not_text"))
      NoteManager.create!(library: @library, name: name, user: @user, body: body, source: "upload", broadcast: false,
        written: @dates[name])
    else
      AttachmentManager.create!(library: @library, name: name, user: @user, io: StringIO.new(bytes),
        byte_size: bytes.bytesize, source: "upload", broadcast: false, written: @dates[name])
    end
    @result.created << name
  rescue ActiveRecord::RecordInvalid, ArgumentError, AttachmentManager::TooLargeError => e
    refuse(name, e.message)
  end

  # Each file the manifest names as a prompt, where the import put it.
  def convert_prompts!(paths)
    imported = (@result.created + @result.updated).to_set
    paths.each do |path|
      next unless imported.include?(path)

      item = item_at(path) or next
      ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt", user: @user) if item.kind == "note"
    rescue ContentItemConverter::NotConvertibleError => e
      refuse(path, e.message)
    end
  end

  def item_at(path)
    *dirs, name = path.split("/")
    folder = nil
    dirs.each do |segment|
      folder = @library.folders.active.where(parent_id: folder&.id).where("lower(name) = ?", segment.downcase).first
      return nil unless folder
    end
    @library.content_items.active.where(folder_id: folder&.id).find_by(name: name)
  end

  # A mirror made again where it was, its parents found or made, and its
  # sync to follow. A folder already at its path is left alone.
  def add_mirror!(mirror)
    *dirs, name = mirror[:path].split("/")
    parent = dirs.reduce(nil) do |above, segment|
      @library.folders.active.where(parent_id: above&.id).where("lower(name) = ?", segment.downcase).first ||
        FolderManager.create!(library: @library, name: segment, parent: above, user: @user, broadcast: false)
    end
    if @library.folders.active.where(parent_id: parent&.id).where("lower(name) = ?", name.downcase).exists?
      return refuse(mirror[:path], I18n.t("factorin_library.library_import.exists"))
    end

    folder = Folder.transaction(requires_new: true) do
      FolderManager.create!(library: @library, name: name, parent: parent, user: @user, broadcast: false).tap do |created|
        created.create_git_source!(source: "github", source_url: mirror[:repository], default_branch: mirror[:ref],
          source_path: mirror[:source_path], auto_sync: mirror[:auto_sync])
      end
    end
    @result.mirrors << mirror[:path]
    folder
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, MirrorReadOnly::Error => e
    refuse(mirror[:path], e.message)
  end

  def refuse(path, why)
    @result.errors[path] = "#{path}: #{why}"
    nil
  end
end
