# frozen_string_literal: true

require "cgi"

# Derives a note's or prompt's ContentLink rows from the links its body
# writes, and keeps every row's target true as the library changes.
#
#   LinkProjector.apply!(item)            # a note or prompt: its own links
#   LinkProjector.target_changed!(record) # anything a link can name, saved
#   LinkProjector.rebuild!(library)       # every file's links, from the files
#
# The body is the only source of a file's links (ContentLinkParser), and the
# rows are the projection: one per distinct reference, naming the file or the
# skill it resolves to (ContentLinkResolver, from the source's own folder), or
# nothing. The note and prompt indexers call .apply! on every save, whatever
# the surface, as they call RequirementsProjector.
#
# A row's target can change without its source being saved: a file or skill
# is created where a broken link points, renamed, moved, archived or brought
# back. Every indexer calls .target_changed! for what it indexed, which
# projects again each file linking to it and each file with a broken link
# that could name it. Archiving a whole folder skips the indexers, so
# SubtreeArchiver drops the targets itself (.targets_gone!).
#
# A file is projected again only under its hold (.reapply!), read fresh: a
# projection never writes the links of a body a save has since replaced.
class LinkProjector
  # The kinds that write links in a body.
  KINDS = %w[note prompt].freeze

  def self.apply!(item) = new(item).apply!

  # Every linking file in the library, projected again, each in a
  # transaction of its own under its hold (.reapply!): a save landing in the
  # middle is either before the read or waits for the write.
  def self.rebuild!(library)
    ContentLink.where(library_id: library.id).where.not(source_id: ContentItem.active.where(kind: KINDS).select(:id)).delete_all
    reapply!(ContentItem.active.where(library: library, kind: KINDS).pluck(:id), wait: true)
  end

  # `record` (a ContentItem, or a skill's Folder) was saved, and may now be
  # what a broken link names: each file with a broken link whose reference
  # could name it is projected again. A link already resolved to a file
  # stays right through an edit to it; what changes where a file is (a move,
  # a rename, an archive) projects its linking files itself (LinkRewriter,
  # .targets_gone!). A skill is saved seldom, and becoming or ceasing to be
  # one changes what a link to its SKILL.md names, so its resolved links are
  # projected again too.
  #
  # `namespace`: the record has just come into the library (created, or
  # brought back), so a link by its name resolved to another file of that
  # name may name it now instead (one beside it wins), and is projected again
  # too.
  def self.target_changed!(record, namespace: false)
    folder_ids = record.is_a?(Folder) ? [record.id] : []
    reresolve!(record.library_id, folder_ids: folder_ids, names: [record.name],
      namesakes: namespace ? [record.name] : [])
  end

  # A folder became a skill or stopped being one: a link to its SKILL.md
  # named the file and now names the skill, or the other way round, and a
  # link to the folder names nothing now. Both are projected again, from the
  # tree as it is.
  def self.kind_changed!(folder)
    manifests = ContentItem.active.where(folder_id: folder.id).where("lower(name) = ?", SkillMd::FILENAME.downcase).pluck(:id)
    reresolve!(folder.library_id, item_ids: manifests, folder_ids: [folder.id], names: [folder.name])
  end

  # Projects again the files with a link resolved to any of `item_ids` or
  # `folder_ids`, those with a link of any of `namesakes` resolved or not,
  # and those with a broken link in the library: all of them, or with
  # `names`, only one whose reference could be one of those names.
  def self.reresolve!(library_id, item_ids: [], folder_ids: [], names: nil, namesakes: [], except: [])
    rows = ContentLink.where(library_id: library_id)
    affected = rows.where(target_item_id: item_ids).or(rows.where(target_folder_id: folder_ids))
    affected = affected.or(rows.where(*naming(namesakes))) if naming(namesakes)
    broken = rows.broken
    if names
      condition = naming(names)
      return reproject(affected, except) unless condition

      broken = broken.where(*condition)
    end
    reproject(affected.or(broken), except)
  end

  # Files and skills archived in bulk: a link to one of them is broken, and
  # an archived file's own links are gone, as its requirements are. A link
  # that named one of two files of the same name names the other now, so a
  # broken link of an archived name is projected again.
  def self.targets_gone!(item_ids: [], folder_ids: [])
    now = Time.current
    ContentLink.where(target_item_id: item_ids).update_all(target_item_id: nil, updated_at: now) if item_ids.any?
    ContentLink.where(target_folder_id: folder_ids).update_all(target_folder_id: nil, updated_at: now) if folder_ids.any?
    ContentLink.where(source_id: item_ids).delete_all if item_ids.any?

    gone = ContentItem.where(id: item_ids).pluck(:library_id, :name) + Folder.where(id: folder_ids).pluck(:library_id, :name)
    gone.group_by(&:first).each do |library_id, pairs|
      names = pairs.map(&:last).uniq
      reresolve!(library_id, names: (names.size > NAMES_AT_ONCE) ? nil : names)
    end
  end

  # More archived names than this mend every broken link in the library
  # instead of those that could name one.
  NAMES_AT_ONCE = 50

  # The files `ids` names, each projected again in a transaction of its own,
  # under its hold and from its current version read past the query cache,
  # so nothing a save commits meanwhile is written over by an older read. One
  # held by another transaction right now is skipped, and projected again,
  # waiting for it, once whatever transaction this is in has committed: the
  # holder may have read the tree before this change landed, or may not
  # project links at all. With `wait`, it is waited for at once.
  def self.reapply!(ids, wait: false)
    lock = wait ? VersionGuard::LOCK : "#{VersionGuard::LOCK} SKIP LOCKED"
    skipped = Array(ids).reject do |id|
      ContentItem.transaction do
        ContentItem.uncached do
          item = ContentItem.lock(lock).find_by(id: id)
          apply!(item) if item
          item || !ContentItem.exists?(id)
        end
      end
    end
    ActiveRecord.after_all_transactions_commit { reapply!(skipped, wait: true) } if skipped.any?
  end

  # A condition on a reference that could name any of `names` (as written or
  # as a link encodes it, "Basic%20Memory"), or nil when none could.
  def self.naming(names)
    stems = Array(names).compact.map { |name| File.basename(name.to_s, ".*") }.reject(&:empty?)
    stems = stems.flat_map { [it, CGI.escapeURIComponent(it)] }.uniq
    return if stems.empty?

    [stems.map { "reference ILIKE ?" }.join(" OR "), *stems.map { "%#{ContentLink.sanitize_sql_like(it)}%" }]
  end
  private_class_method :naming

  def self.reproject(rows, except)
    reapply!(rows.distinct.pluck(:source_id) - Array(except))
  end
  private_class_method :reproject

  def initialize(item)
    @item = item
  end

  def apply!
    return clear! unless linking?

    targets = ContentLinkParser.links(body).map(&:reference).uniq.to_h { |reference| [reference, resolve(reference)] }
    write_rows!(targets)
    targets
  end

  private

  def linking? = KINDS.include?(@item.kind) && !@item.is_archived?

  def body = @item.to_facade.payload["body"].to_s

  # [target_item_id, target_folder_id] for what `reference` names from this
  # file, or [nil, nil]. A link to a skill's SKILL.md names the skill.
  def resolve(reference)
    result = ContentLinkResolver.lookup(origin: @item, link_target_path: reference)
    return [nil, nil] unless result

    case result[:kind]
    when "skill" then [nil, result[:folder].id]
    when "folder" then [nil, nil]
    else [result[:content_item]&.id, nil]
    end
  rescue ArgumentError
    [nil, nil]
  end

  # One row per reference: unchanged rows are left alone, so a save that
  # links to the same things writes nothing.
  def write_rows!(targets)
    rows = ContentLink.where(source_id: @item.id)
    rows.where.not(reference: targets.keys).delete_all
    existing = rows.index_by(&:reference)
    targets.each do |reference, (item_id, folder_id)|
      row = existing[reference] || ContentLink.new(source_id: @item.id, reference: reference)
      row.assign_attributes(library_id: @item.library_id, target_item_id: item_id, target_folder_id: folder_id)
      row.save! if row.changed?
    end
    @item.association(:outgoing_links).reset
  end

  def clear!
    ContentLink.where(source_id: @item.id).delete_all
    @item.association(:outgoing_links).reset
    nil
  end
end
