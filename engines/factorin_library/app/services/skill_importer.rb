# frozen_string_literal: true

# Imports one skill a person uploaded: the folder it lives in, or a ZIP of that
# folder. The drop zone takes either, and by the time this is called both are
# the same thing — a list of files, each beside the path it had on disk.
#
# The writing is the folder upload's, done through FolderUploader: the files are
# laid out in a tempdir, materialized into a folder without pruning, and the
# folder becomes a skill because SkillDiscovery finds its SKILL.md. So a support
# file is typed the same way whichever way it came in — markdown is a note,
# anything else an attachment — exactly as a git mirror and a folder upload type
# it. What this adds is the one thing the skill form knows and the folder form
# does not: the upload is *one* skill, so it gets a folder of its own even when
# its files arrived loose.
#
# Three shapes, because all three are real things people have:
#
#   my-skill/SKILL.md, my-skill/references/…   — a folder, chosen or dropped
#   my-skill.zip holding my-skill/SKILL.md     — the same folder, in one part
#   SKILL.md, references/…                     — the skill's files at the top
#
# The folder's name is the directory's, kebab-normalized, because a skill's name
# *is* its folder's name — SkillDiscovery rewrites the manifest's `name` to
# match — and reading it from anywhere else is how one skill ends up with two
# names. Only the third shape has no directory to read, and there the archive's
# name, then the manifest's own `name`, is the last thing left to go on.
#
# A name already taken at the destination is added to rather than uniquified,
# which is also what makes a large upload work: the browser sends it in batches
# of fifty, and every batch after the first has to find the folder the first one
# made.
#
# Nothing is refused here for not being a skill. A folder with no SKILL.md in it
# lands as a folder — the files are the person's either way — and the caller is
# the one that says so.
class SkillImporter
  class ImportError < StandardError; end

  # folder — what the upload landed in, skill or not
  # files  — a FolderUploader::Result: what was written, and what was refused
  Result = Struct.new(:folder, :files) do
    def skill? = folder.skill?

    def skill = Skill.facade_from(folder)

    # Why it is not one, in FolderManager's words, since FolderManager is what
    # would have converted it. It has an answer for every case but one — a name
    # that normalizes here and not there — so there is a sentence for that too.
    def refusal
      FolderManager.convert_to_skill_error(folder) || "#{folder.name} could not be read as a skill."
    end
  end

  def initialize(library:, files:, user:, parent_folder: nil)
    @library = library
    @files = files
    @user = user
    @parent_folder = parent_folder
  end

  def self.call(library:, files:, user:, parent_folder: nil)
    new(library: library, files: files, user: user, parent_folder: parent_folder).call
  end

  # Asked here, before the folder exists: the files are written through the
  # materializer, which writes as the system.
  def call
    RoleGuard.authorize!(@library, :create, actor: @user, record: @parent_folder)
    raise ImportError, "Choose a skill folder to upload." if @files.blank?
    if @parent_folder&.contents_mirrored?
      raise ImportError, "#{@parent_folder.name} mirrors a repository; its files come from there."
    end

    Dir.mktmpdir("skill-import") do |tmpdir|
      dates = {}
      result = FolderUploader::Result.new(
        created: [], updated: [], errors: FolderUploader.stage!(@files, directory: tmpdir, dates: dates)
      )
      root, name = skill_root(tmpdir)
      raise ImportError, "Drop the folder a skill lives in, or a ZIP of that folder." if name.blank?

      dates = FolderUploader.dates_under(dates, File.basename(root)) unless root == tmpdir
      folder = Folder.transaction do
        destination(name).tap do |target|
          FolderUploader.add_directory(folder: target, directory: root, user: @user, result: result, dates: dates)
        end
      end
      LibraryChanges.tree_changed(library: @library) if result.changed?

      Result.new(folder: folder.reload, files: result)
    end
  rescue ImportError, FolderUploader::Error, ArgumentError
    raise
  rescue => e
    Rails.logger.error("Skill import failed: #{e.class} #{e.message}\n#{e.backtrace.first(5).join("\n")}")
    raise ImportError, "Import failed: #{e.message}"
  end

  private

  # Where the skill's files start, and what the folder they go in is called: a
  # lone top-level directory is the skill, and its name is the skill's name.
  def skill_root(tmpdir)
    entries = Dir.children(tmpdir).reject { |e| ContentTreeMaterializer.os_noise?(e) }
    if entries.size == 1 && File.directory?(File.join(tmpdir, entries.first))
      [File.join(tmpdir, entries.first), SkillMd.normalize_name(entries.first)]
    else
      [tmpdir, SkillMd.normalize_name(archive_name || declared_name(tmpdir))]
    end
  end

  # The name of the ZIP the skill arrived in, without its extension. Only a
  # skill whose files sat at the top of one gets named this way; a ZIP holding a
  # folder is named after the folder, like every other upload.
  def archive_name
    File.basename(FolderUploader.lone_archive_name(@files).to_s, ".*").presence
  end

  # Last resort: files that arrived with no folder around them and no archive to
  # be named after. The manifest's own `name` is all that is left.
  def declared_name(dir)
    manifest = Dir.children(dir).find { |e| e.match?(/\Askill\.md\z/i) }
    return nil unless manifest

    SkillSchemaV1.parse_skill_md(File.read(File.join(dir, manifest), encoding: "utf-8"))[:frontmatter]["name"]
  rescue => e
    Rails.logger.info("Skill import: SKILL.md frontmatter unreadable, so there is no name in it: #{e.message}")
    nil
  end

  # The folder the files go in: the one already there under that name, or a new
  # one. Found rather than uniquified, so a second batch adds to what the first
  # made and re-uploading a skill updates it instead of leaving a -2 beside it.
  def destination(name)
    existing = Folder.active.where(library_id: @library.id, parent_id: @parent_folder&.id)
      .where("lower(name) = ?", name.downcase).first
    return Folder.create!(library: @library, parent: @parent_folder, name: name) unless existing

    if existing.contents_mirrored?
      raise ImportError, "#{existing.name} mirrors a repository; its files come from there."
    end

    existing
  end
end
