# frozen_string_literal: true

# A few numbers about a library worth being proud of, counted from what is in
# it now, for its plate (LibraryVisualization::PageComponent). Nothing here
# needs history, which an imported library lacks, and nothing names a file.
#
#   files        every file
#   folders      every folder but a skill and what is inside one
#   links        the links between files that resolve
#   linked       the share of files linked to or from another
#   skills       every skill
#   most_linked  the most links into one file
#
# One query each, over the whole library: the plate is drawn only for a
# member whose role reaches all of it.
#
# A host adds stats of its own after these, in the same Stat shape, by
# answering #extra_stats from a module prepended through the :library_stats
# load hook. The page draws them without knowing what they are.
class LibraryStats
  # value: the number, or a string where it is not one ("64%").
  # label: what follows it ("files", "linked").
  Stat = Data.define(:key, :value, :label)

  # The three the plate carries until the person picks others, in its order.
  PLATE_KEYS = %i[folders files links].freeze

  def self.for(library) = new(library)

  def initialize(library)
    @library = library
  end

  attr_reader :library

  def stats = @stats ||= core_stats + extra_stats

  def plate_stats = PLATE_KEYS.map { |key| stats.find { it.key == key } }

  # Every stat, the plate's own first, for the person to pick from.
  def choices = plate_stats + (stats - plate_stats)

  # A host's own stats, drawn after the library's.
  def extra_stats = []

  private

  def core_stats
    [
      stat(:files, file_count),
      stat(:folders, folder_count),
      stat(:links, link_count),
      (Stat.new(key: :linked, value: "#{(100.0 * linked_count / file_count).round}%", label: label(:linked, 2)) if file_count.positive?),
      (stat(:skills, skill_count) if skill_count.positive?),
      (stat(:most_linked, most_linked) if most_linked.positive?)
    ].compact
  end

  def stat(key, value) = Stat.new(key: key, value: value, label: label(key, value))

  def label(key, count) = I18n.t("factorin_library.library_stats.#{key}", count: count)

  def items = ContentItem.active.where(library_id: library.id)

  def folders = Folder.active.where(library_id: library.id)

  # Links from a file to a file or a skill, both still in the library.
  def resolved_links
    links = ContentLink.arel_table
    ContentLink.resolved.where(library_id: library.id, source_id: items.select(:id))
      .where(links[:target_item_id].eq(nil).or(links[:target_item_id].in(items.select(:id).arel)))
      .where(links[:target_folder_id].eq(nil).or(links[:target_folder_id].in(folders.select(:id).arel)))
  end

  def file_count = @file_count ||= items.count

  def folder_count
    @folder_count ||= folders.where(kind: nil).where(<<~SQL.squish).count
      NOT EXISTS (
        SELECT 1 FROM folders skills
        WHERE skills.library_id = folders.library_id AND skills.kind = 'skill' AND NOT skills.is_archived
          AND left(folders.path, length(skills.path) + 1) = skills.path || '/'
      )
    SQL
  end

  def link_count = @link_count ||= resolved_links.count

  def skill_count = @skill_count ||= folders.skills.count

  # Files with a link out or a link in.
  def linked_count
    links = resolved_links
    items.where(id: links.select(:source_id)).or(items.where(id: links.select(:target_item_id))).count
  end

  def most_linked
    @most_linked ||= resolved_links.where.not(target_item_id: nil).group(:target_item_id)
      .order(Arel.sql("COUNT(*) DESC")).limit(1).count.values.first || 0
  end

  ActiveSupport.run_load_hooks(:library_stats, self)
end
