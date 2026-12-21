# frozen_string_literal: true

# Exports a whole library as a ZIP file, mirroring the folder tree:
# every content item at its path (skills included — a skill is just a folder
# whose subtree ships SKILL.md and its support files).
#
# Beside the tree, at `<slug>/.factorin-library.json` (MANIFEST), is what the
# files alone cannot say: the library's name, and each mirror's repository,
# ref and path in that repository, which files are prompts (a prompt is
# a markdown file like a note, and reads as one without it), and when each
# file was written and last changed (WrittenAt), since a copy's own dates
# would be the day it was made. A mirror's files
# are not in the archive: the repository is their truth, and LibraryImporter
# adds each mirror again from its record and syncs it.
class LibraryExporter
  # The manifest's name inside the library's directory. A dotfile, so an
  # upload of the unpacked directory ignores it like any other.
  MANIFEST = ".factorin-library.json"
  FORMAT = "factorin-library-export"
  FORMAT_VERSION = 1

  def initialize(library:)
    @library = library
    @renderer = ContentItemRenderer.new
    @prompts = []
    @files = {}
  end

  def call
    require "zip"

    Zip::OutputStream.write_buffer do |zip|
      export_folder(zip, nil, @library.slug)
      # Last, once the walk has found the prompts.
      zip.put_next_entry("#{@library.slug}/#{MANIFEST}")
      zip.write(JSON.pretty_generate(manifest))
    end.string
  end

  # What the manifest says, as a hash.
  def manifest
    {
      format: FORMAT,
      version: FORMAT_VERSION,
      exported_at: Time.current.iso8601,
      library: {name: @library.name, slug: @library.slug},
      mirrors: mirrors,
      prompts: @prompts,
      files: @files
    }
  end

  private

  # Each live mirror, by its path here: the repository, the ref it follows,
  # the subtree of the repository it reads, and whether it asked to be kept
  # in sync. Only GitHub sources are mirrors (Folder#mirror?).
  def mirrors
    @mirrors ||= Folder.active.mirrors.where(library_id: @library.id).includes(:git_source).order(:path).filter_map do |folder|
      source = folder.git_source
      next unless source&.github?

      {
        path: folder.path,
        repository: source.source_url,
        ref: source.ref,
        source_path: source.subtree_path,
        auto_sync: source.auto_sync?
      }
    end
  end

  def mirror_paths = @mirror_paths ||= mirrors.to_set { it[:path] }

  # A file's path in the library, without the archive's top directory.
  def relative_path(prefix, name) = [prefix.delete_prefix(@library.slug).delete_prefix("/").presence, name].compact.join("/")

  def export_folder(zip, folder, prefix)
    ContentItem.active.where(library_id: @library.id, folder_id: folder&.id).order(:name).each do |item|
      # Render before opening the entry: a failure after put_next_entry would
      # leave an empty file in the zip, which reads as "this note is blank"
      # rather than "this note could not be exported". That matters most for an
      # attachment, whose bytes are a network call away.
      #
      # The renderer decides the encoding — it is the only thing here that knows
      # whether these bytes are text.
      rendered = @renderer.render(item)
      zip.put_next_entry("#{prefix}/#{item.name}")
      zip.write(rendered)
      @prompts << relative_path(prefix, item.name) if item.kind == "prompt"
      @files[relative_path(prefix, item.name)] = {
        written: item.written_on.iso8601, updated: item.current_version&.written_on&.iso8601
      }.compact
    rescue => e
      Rails.logger.error("Failed to export content item #{item.id}: #{e.message}")
    end

    Folder.active.where(library_id: @library.id, parent_id: folder&.id).order(:name).each do |child|
      next if mirror_paths.include?(child.path)

      export_folder(zip, child, "#{prefix}/#{child.name}")
    end
  end
end
