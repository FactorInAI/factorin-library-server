# frozen_string_literal: true

# A library drawn as one picture, the growth wheel, for a member whose role
# reaches the whole library to keep or post (LibraryVisualization::PageComponent).
#
# This gathers what the wheel is made of, in four queries and no walk over
# files: the folders, the files with the year each was written (WrittenAt),
# the links between them (ContentLink) and how often each was rewritten
# here (ContentVersion). Layout weighs and places it all, and the drawing
# (library_plate_controller.js) draws the page's still, the image and every
# frame of the video from the one layout.
#
# Each file falls in one slice: a folder at the root holds everything under
# it, the files at the top level make a slice of their own, and every skill
# shares one, wherever it sits. A link to a skill is drawn to its SKILL.md.
#
# Nothing on the plate names a file. Names, when the person turns them on,
# are the root folders' and nothing deeper.
#
# The plate is numbered by the library's age in days, its first day plate 1,
# so a plate posted again shows the library grown and says how long it took.
# Nothing is counted or stored to number it.
class LibraryPlate
  SKILL_FILE = "skill.md"
  # Versions that arrived rather than were written here: a mirror's sync, a
  # copy's, the system's own. They say nothing of what a person works on.
  ARRIVED = %w[git copy_sync system].freeze

  def self.for(library) = new(library)

  def initialize(library)
    @library = library
  end

  attr_reader :library

  # The number this plate carries: the days since the library was made, its
  # first day 1.
  def number(today: Date.current) = (today - library.created_at.to_date).to_i + 1

  def layout(names: false) = (@layouts ||= {})[names] ||= Layout.new(groups: groups, files: files, links: links, names: names,
    rest_name: I18n.t("factorin_library.library_plate.rest"))

  # Both layouts the page switches between, names off and on.
  def as_json(*) = {number: number, plain: layout(names: false).as_json, named: layout(names: true).as_json}

  private

  # id => [parent_id, kind, name] for every folder not archived.
  def folders
    @folders ||= Folder.active.where(library_id: library.id).pluck(:id, :parent_id, :kind, :name)
      .to_h { |id, parent_id, kind, name| [id, [parent_id, kind, name]] }
  end

  # [id, folder_id, name, kind, year] for every file not archived whose
  # folder is not either.
  def items
    @items ||= ContentItem.active.where(library_id: library.id)
      .pluck(:id, :folder_id, :name, :kind, Arel.sql("EXTRACT(YEAR FROM COALESCE(content_items.written_at, content_items.created_at))::integer"))
      .select { |_id, folder_id| folder_id.nil? || folders.key?(folder_id) }
  end

  # The slice a folder's files fall in: :skills inside a skill, else the
  # root folder above it.
  def slice_of(folder_id)
    @slice_of ||= {}
    @slice_of.fetch(folder_id) do
      parent_id, kind = folders.fetch(folder_id)
      @slice_of[folder_id] =
        if kind == "skill" then :skills
        elsif parent_id.nil? || !folders.key?(parent_id) then folder_id
        else slice_of(parent_id)
        end
    end
  end

  # The slices' files, by name; Layout weighs them into the order they go
  # round, equal ones keeping this one.
  def groups
    @groups ||= begin
      ids = Hash.new { |hash, key| hash[key] = [] }
      items.each { |id, folder_id| ids[folder_id ? slice_of(folder_id) : :top] << id }
      roots = folders.select { |id, (parent_id, kind)| parent_id.nil? && kind != "skill" }
        .sort_by { |_id, (_parent, _kind, name)| name.downcase }
      [{key: :top, name: I18n.t("factorin_library.library_plate.top_level"), ids: ids[:top]}] +
        roots.map { |id, (_parent, _kind, name)| {key: id, name: name, ids: ids[id]} } +
        [{key: :skills, name: I18n.t("factorin_library.library_plate.skills"), ids: ids[:skills]}]
    end
  end

  # id => {year:, attachment:, links:, edits:}, a file's links counted both
  # ways.
  def files
    @files ||= begin
      degree = Hash.new(0)
      links.flatten.each { degree[it] += 1 }
      items.to_h { |id, _folder, _name, kind, year|
        [id, {year: year, attachment: kind == "attachment", links: degree[id], edits: edits[id]}]
      }
    end
  end

  # id => how many times the file was rewritten here: its versions after
  # the first, leaving out those that arrived (ARRIVED).
  def edits
    @edits ||= ContentVersion.joins(:content_item).where(content_items: {library_id: library.id})
      .where("content_versions.version_number > 1")
      .where("content_versions.source IS NULL OR content_versions.source NOT IN (?)", ARRIVED)
      .group(:content_item_id).count.tap { it.default = 0 }
  end

  # Each pair of files linked, once, whichever way the link runs.
  def links
    @links ||= begin
      present = items.to_set(&:first)
      skill_files = items.select { |_id, folder_id, name| folder_id && name.downcase == SKILL_FILE }
        .to_h { |id, folder_id| [folder_id, id] }
      ContentLink.resolved.where(library_id: library.id).pluck(:source_id, :target_item_id, :target_folder_id)
        .filter_map { |from, item_id, folder_id|
          to = item_id || skill_files[folder_id]
          [from, to].sort if to && from != to && present.include?(from) && present.include?(to)
        }
        .uniq
    end
  end
end
