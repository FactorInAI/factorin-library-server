# frozen_string_literal: true

require "tmpdir"

# Adds a directory a person uploaded to a folder in the library, keeping its
# shape: folders as folders, files as files, and any folder holding a SKILL.md
# as a skill.
#
#   FolderUploader.call(folder: folder, files: [{path: "refs/a.md", file: upload}], user: user)
#
# The browser hands over each file paired with the relative path it had on
# disk — Rack keeps only a filename's basename, so the path travels as its own
# parameter. The service lays the pairs out in a tempdir under those paths and
# materializes the tempdir against the folder without pruning, so an upload is
# additive: dropping one file into a folder of fifty adds one file. It is also
# idempotent by content, because that is what the materializer already does.
#
# A ZIP that arrives on its own is a folder that traveled in one part, so it is
# unpacked rather than stored: its entries are written where the person's own
# folder would have gone. A ZIP beside other files is a file like any other — an
# attachment that happens to be an archive is a thing people keep, and nobody
# zips a folder and then adds loose files to the same upload.
#
# Path handling is the whole of this service's own logic. An absolute path, a
# `..` segment, a NUL, an empty segment or a path deeper than MAX_DEPTH is
# refused as a row-level error, the way the materializer reports a collision,
# so one bad path does not fail the tree. The batch-wide caps — file count and
# total bytes — refuse the whole upload, since there is nothing partial to do.
#
# `folder: nil` is the library root, which has no Folder row: each top-level
# directory of the upload becomes (or is found as) a root folder and is
# materialized on its own, and each loose file at the top becomes a root file,
# a note when it is markdown and an attachment otherwise, so folders and files
# dropped together land together. A root file already there of the same kind
# is updated when its bytes differ, as the materializer updates one inside a
# folder. Everything under a mirror belongs to the repository, and that is
# refused before anything is written.
class FolderUploader
  class Error < StandardError; end
  class LimitError < Error; end
  class ReadOnlyError < Error; end

  MAX_FILES = ENV.fetch("FOLDER_UPLOAD_MAX_FILES", 2000).to_i
  MAX_DEPTH = ENV.fetch("FOLDER_UPLOAD_MAX_DEPTH", 32).to_i

  # `folder` is the one folder the upload was, when it was a single directory
  # (or a ZIP of one), after discovery has had its say on the name; nil when
  # the upload was loose files or more than one directory. It is answered from
  # what the upload held, not from what changed, so a batch that changed
  # nothing still knows where it went.
  Result = Struct.new(:created, :updated, :errors, :folder) do
    def changed? = created.any? || updated.any?

    # What the batch did, in one sentence. Lives here rather than in the
    # controller because it is a fact about the result.
    def notice
      scope = "factorin_library.folder_uploader"
      if created.any? && updated.any?
        I18n.t("#{scope}.added_and_updated", count: created.size, updated: updated.size)
      elsif created.any?
        I18n.t("#{scope}.added", count: created.size)
      elsif updated.any?
        I18n.t("#{scope}.updated", count: updated.size)
      else
        I18n.t("#{scope}.nothing")
      end
    end

    # What it could not do. Three by name and a count for the rest: a directory
    # upload can fail on hundreds of files, and a flash carrying all of them is
    # a flash nobody reads.
    def alert
      return nil if errors.empty?

      shown = errors.first(3).map do |path, message|
        message.include?(path) ? message : I18n.t("factorin_library.folder_uploader.error", path: path, message: message)
      end
      more = errors.size - shown.size
      shown.join(" ") + (more.positive? ? " #{I18n.t("factorin_library.folder_uploader.more", count: more)}" : "")
    end
  end

  class << self
    # The most bytes one upload may hold in all, read from the configuration
    # on each call.
    def max_total_bytes = FactorinLibrary.config.folder_upload_max_bytes

    def call(library:, folder:, files:, user:)
      new(library: library, folder: folder, files: files, user: user).call
    end

    # The [{path:, file:, modified:}] entries a multipart directory upload
    # arrives as. Each `files[i][file]` travels beside its `files[i][path]`
    # because Rack keeps only a filename's basename, and beside the time the
    # file was last modified on the person's disk, `files[i][modified]`, in
    # milliseconds since the epoch as the browser's File.lastModified says
    # it. Rails reads the indexed form as a hash keyed by index, which request
    # parameters hand over as `to_unsafe_h`. An entry without bytes is
    # dropped.
    def entries_from(params)
      raw = params[:files]
      raw = raw.to_unsafe_h.values if raw.respond_to?(:to_unsafe_h)
      Array(raw).filter_map do |entry|
        next unless entry.respond_to?(:[])
        file = entry[:file] || entry["file"]
        next unless file.respond_to?(:read)
        modified = (entry[:modified] || entry["modified"]).to_s
        {path: (entry[:path] || entry["path"]).to_s, file: file,
         modified: modified.match?(/\A\d{1,15}\z/) ? Time.at(modified.to_i / 1000.0) : nil}
      end
    end

    # Lay an upload out under `directory`: each file at the path it had on disk,
    # and a lone ZIP unpacked into the entries it holds. Returns
    # {path => message} for the rows it refused; the caps raise.
    #
    # `dates`, when given, is filled with when each file staged was written,
    # by the path it is staged at (WrittenAt::Dates): the modified time an
    # entry brought, or a ZIP entry's own. A ZIP whose entries all carry one
    # time was stamped by whatever made it, so its times say nothing and are
    # left out.
    #
    # The skill importer stages through here too, so one set of rules decides
    # what an uploaded path may be however the upload arrived. A library's
    # import stages a whole library, and brings its own count (max_files).
    def stage!(files, directory:, max_files: MAX_FILES, dates: nil)
      raise ArgumentError, "Choose a folder to upload." if files.blank?

      errors = {}
      staged = {}
      if lone_archive_name(files)
        unpack_archive!(files.first[:file], into: directory, errors: errors, max_files: max_files, times: staged)
        staged.clear if staged.values.uniq.size < 2
      else
        assert_within_limits!(files.size, files.sum { |entry| byte_size(entry[:file]) }, max_files: max_files)
        files.each do |entry|
          path = clean_path(entry[:path], fallback: filename_of(entry[:file]), errors: errors)
          next unless path

          write_file(entry[:file], File.join(directory, path))
          staged[path] = entry[:modified]
        end
      end
      staged.each do |path, time|
        time = WrittenAt.clean(time)
        dates[path] = WrittenAt::Dates.at(time) if dates && time
      end
      errors
    end

    # The part of `dates` (as .stage! fills it) under the directory `prefix`
    # names, keyed from inside it.
    def dates_under(dates, prefix)
      prefix = "#{prefix.delete_suffix("/")}/"
      dates.each_with_object({}) do |(path, written), under|
        under[path.delete_prefix(prefix)] = written if path.start_with?(prefix)
      end
    end

    # The filename of the single ZIP an upload is, or nil when it is anything
    # else. The skill importer reads it too: an archive is the only name a
    # skill's files have when they came wrapped in nothing but the archive.
    def lone_archive_name(files)
      return nil unless files.size == 1

      entry = files.first
      name = File.basename((entry[:path].presence || filename_of(entry[:file]).to_s).tr("\\", "/"))
      (File.extname(name).downcase == ".zip") ? name : nil
    end

    # Add one directory on disk to one folder: the materializer, then discovery,
    # then a version of every skill it found. The skill importer writes through
    # here too, so a skill's folder and a plain one are added the same way.
    #
    # A block runs between the two, while every folder still has the name it
    # arrived with: discovery renames a folder it converts to a skill.
    #
    # `dates`: when each file under `directory` was written, by its path
    # there (.stage!, .dates_under).
    def add_directory(folder:, directory:, user:, result:, prefix: "", dates: {})
      materialized = ContentTreeMaterializer.call(
        folder: folder, directory: directory, source: "upload", user: user,
        prune: false, transform: SkillDiscovery.skill_md_canonicalizer(folder), dates: dates
      )
      yield if block_given?
      # Discovery's own answer, for the reason it gives: it renames what it
      # converts, so a second query with `folder` as it was would miss.
      SkillDiscovery.discover!(folder).find_each do |skill|
        SkillVersioner.record!(skill, source: "upload", user: user)
      end

      result.created.concat(materialized.created.map { |p| "#{prefix}#{p}" })
      result.updated.concat(materialized.updated.map { |p| "#{prefix}#{p}" })
      materialized.errors.each { |p, message| result.errors["#{prefix}#{p}"] = message }
      result
    end

    # Every rule about a relative path, in one place. Returns the path to write
    # under, or nil after recording why not. Backslashes are treated as
    # separators because a Windows picker hands them over that way.
    def clean_path(raw, fallback:, errors:)
      path = raw.to_s.tr("\\", "/")
      path = fallback.to_s if path.blank?
      label = path.presence || fallback.to_s.presence || "(unnamed)"

      if path.include?("\0")
        return refuse(errors, label, "contains a NUL byte")
      elsif path.start_with?("/") || path.match?(/\A[A-Za-z]:/)
        return refuse(errors, label, "is an absolute path; upload paths are relative to the folder")
      end

      segments = path.split("/")
      if segments.empty? || segments.any?(&:blank?)
        return refuse(errors, label, "has an empty segment")
      elsif segments.include?("..") || segments.include?(".")
        return refuse(errors, label, "steps outside the folder")
      elsif segments.size > MAX_DEPTH
        return refuse(errors, label, "is nested more than #{MAX_DEPTH} levels deep")
      end

      path
    end

    def refuse(errors, path, why)
      errors[path] = "#{path} #{why}."
      nil
    end

    private

    # The caps are read off the *uncompressed* sizes as the entries are counted,
    # because a small archive can hold a very large tree.
    # `times` is filled with each entry's modified time, by its path.
    def unpack_archive!(file, into:, errors:, max_files:, times:)
      require "zip"

      files = 0
      bytes = 0
      each_archive_entry(file) do |entry|
        next unless entry.file?

        # The path rules come first, because `..` is a dotfile to the noise
        # test: an entry that climbs out of the tree would be dropped quietly
        # rather than refused by name.
        path = clean_path(entry.name, fallback: nil, errors: errors)
        next if path.nil? || ContentTreeMaterializer.os_noise?(path)

        files += 1
        bytes += entry.size.to_i
        assert_within_limits!(files, bytes, max_files: max_files)

        write_file(entry.get_input_stream, File.join(into, path))
        times[path] = entry.time
      end
    end

    def each_archive_entry(file, &block)
      if file.respond_to?(:path) && file.path.present?
        Zip::File.open(file.path) { |zip| zip.each(&block) }
      else
        buffer = file.is_a?(StringIO) ? file.tap(&:rewind) : StringIO.new(file.to_s.b)
        Zip::File.open_buffer(buffer) { |zip| zip.each(&block) }
      end
    rescue Zip::Error => e
      raise Error, "That ZIP could not be read: #{e.message}"
    end

    def assert_within_limits!(files, bytes, max_files:)
      raise LimitError, "An upload may hold at most #{max_files} files." if files > max_files
      return unless bytes > max_total_bytes

      raise LimitError,
        "The upload exceeds #{ActiveSupport::NumberHelper.number_to_human_size(max_total_bytes)} in total."
    end

    # Streams rather than reads into memory, so a large attachment never sits in
    # a Ruby string. Every upload object responds to read — a Rack or Rails
    # UploadedFile delegates to its tempfile, and so does a ZIP entry's input
    # stream — and a bare IO is taken as is. The tempfile is not read by path:
    # one built over a StringIO has none.
    def write_file(file, destination)
      FileUtils.mkdir_p(File.dirname(destination))
      if file.respond_to?(:read)
        file.rewind if file.respond_to?(:rewind)
        File.open(destination, "wb") { |out| IO.copy_stream(file, out) }
      else
        File.binwrite(destination, file.to_s.b)
      end
    end

    def byte_size(file)
      return file.size.to_i if file.respond_to?(:size) && !file.is_a?(String)
      file.to_s.bytesize
    end

    def filename_of(file)
      file.respond_to?(:original_filename) ? file.original_filename : nil
    end
  end

  # files: [{path: String, file: #read or #tempfile}]
  def initialize(library:, folder:, files:, user:)
    @library = library
    @folder = folder
    @files = files
    @user = user
    @errors = {}
    @dates = {}
  end

  def call
    RoleGuard.authorize!(@library, :create, actor: @user, record: @folder)
    if @folder&.contents_mirrored?
      raise ReadOnlyError, "#{@folder.name} mirrors a repository; its files come from there."
    end

    result = Result.new(created: [], updated: [], errors: @errors)

    Dir.mktmpdir("folder-upload") do |tmpdir|
      @errors.merge!(self.class.stage!(@files, directory: tmpdir, dates: @dates))
      @lone_directory = lone_directory(tmpdir)

      Folder.transaction do
        if @folder
          self.class.add_directory(folder: @folder, directory: tmpdir, user: @user, result: result, dates: @dates) do
            result.folder = @lone_directory && uploaded_folder(@folder, @lone_directory)
          end
        else
          materialize_at_root!(tmpdir, result)
        end
      end
    end

    # By id, so a folder discovery renamed answers with its new path.
    result.folder&.reload

    LibraryChanges.tree_changed(library: @library) if result.changed?
    result
  end

  private

  # The name of the one directory the staged upload holds at its top, or nil
  # when it holds loose files or several directories.
  def lone_directory(tmpdir)
    children = Dir.children(tmpdir)
    return nil unless children.one? && File.directory?(File.join(tmpdir, children.first))

    children.first
  end

  # The folder the lone directory landed in, found as the materializer finds
  # it: by the name it spells, or failing that the skill it was renamed to, so a
  # second batch of `Web Perf/` lands on the `web-perf` skill it added to.
  def uploaded_folder(parent, name)
    children = parent.children.active
    children.find_by("lower(name) = ?", name.downcase) || begin
      kebab = SkillMd.normalize_name(name)
      children.skills.find_by("lower(name) = ?", kebab) if kebab.present?
    end
  end

  # One root folder per top-level directory; the materializer takes it from
  # there. A folder at the root that already has the name is the one used, so
  # uploading `refs/` twice adds to `refs` rather than making a second one. A
  # loose file is a root file (add_root_file!).
  def materialize_at_root!(tmpdir, result)
    Dir.children(tmpdir).sort.each do |name|
      next if ContentTreeMaterializer.os_noise?(name)

      full = File.join(tmpdir, name)
      unless File.directory?(full)
        add_root_file!(name, full, result, @dates[name])
        next
      end

      target = @library.folders.active.roots.where("lower(name) = ?", name.downcase).first ||
        Folder.create!(library: @library, parent: nil, name: name)
      if target.contents_mirrored?
        refuse(name, "mirrors a repository; its files come from there")
        next
      end

      result.folder = target if name == @lone_directory
      self.class.add_directory(
        folder: target, directory: full, user: @user, result: result, prefix: "#{name}/",
        dates: self.class.dates_under(@dates, name)
      )
    rescue ActiveRecord::RecordInvalid => e
      refuse(name, e.message)
    end
  end

  # A loose file at the root, written through its kind's manager: created, or
  # updated when a root file of the same kind has the name and other bytes.
  # Each in a savepoint of its own, so a file refused part way through its
  # write (one too large) leaves nothing behind while the others land.
  def add_root_file!(name, full, result, written)
    ActiveRecord::Base.transaction(requires_new: true) { write_root_file!(name, full, result, written) }
  rescue ActiveRecord::RecordInvalid, ArgumentError, AttachmentManager::TooLargeError => e
    refuse(name, e.message)
  end

  def write_root_file!(name, full, result, written)
    bytes = File.binread(full)
    markdown = ContentItem.markdown_name?(name)
    body = markdown ? (TextBytes.decode(bytes) or return refuse(name, "is not UTF-8 text")) : nil
    existing = @library.content_items.active.where(folder_id: nil).find_by("lower(name) = ?", name.downcase)

    if existing.nil?
      if markdown
        NoteManager.create!(library: @library, name: name, user: @user, body: body, source: "upload",
          broadcast: false, written: written)
      else
        AttachmentManager.create!(library: @library, name: name, user: @user,
          io: StringIO.new(bytes), byte_size: bytes.bytesize, source: "upload", broadcast: false, written: written)
      end
      result.created << name
    elsif (existing.kind == "attachment") == markdown
      refuse(name, "is already at the library root as another kind of file")
    elsif !unchanged?(existing, markdown ? body : bytes)
      args = markdown ? {body: body, user_frontmatter: {}} : {io: StringIO.new(bytes), byte_size: bytes.bytesize}
      ContentItem.kind_class(existing.kind, :manager_class)
        .update!(item_id: existing.id, user: @user, source: "upload", broadcast: false, written: written, **args)
      result.updated << name
    end
  end

  # Whether a root file already holds these bytes: a note as a save would
  # store them, an attachment by its size, then its content hash where the
  # etag is one, else its stored bytes (a staged upload's etag is not a hash).
  def unchanged?(item, content)
    payload = item.current_payload
    return ContentBytes.render(kind: item.kind, payload: payload) == "#{content.rstrip}\n" unless item.kind == "attachment"

    file = payload["file"] || {}
    return false unless file["byte_size"].to_i == content.bytesize

    etag = file["etag"].to_s
    return etag == Digest::SHA256.hexdigest(content) if etag.match?(/\A\h{64}\z/)

    ContentBytes.render(kind: item.kind, payload: payload).b == content.b
  rescue FactorinLibrary::Storage::Error
    false
  end

  def refuse(path, why)
    self.class.refuse(@errors, path, why)
  end
end
