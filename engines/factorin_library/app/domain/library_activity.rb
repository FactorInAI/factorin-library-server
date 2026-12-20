# frozen_string_literal: true

# What happened in a library, newest first, as one person may see it: every
# version written, every file, folder or skill archived or brought back, and
# every sync of a mirror, a page at a time (Activity::FeedComponent draws it).
#
# An entry is a component answering #at, the time it sorts by. The core's are
# Activity::VersionRowComponent and Activity::EventRowComponent.
#
# What the person sees is ReachableLibraries' answer, asked in the queries
# themselves: a custom member's feed holds the files and folders their grants
# reach, and is paged over those alone. The path an entry shows is read in the
# query that asks whether they reach it (#with_subjects), so a file moved out
# of their reach while a page is read is never named where it went.
#
# A sync writes a version of every file it changed, and the feed says that
# once: those versions are left to the files' own histories, and the mirror's
# LibraryEvent stands for them. A member who reaches files inside a mirror
# but not the mirror itself cannot be shown its sync, so they see the sync's
# versions of the files they reach instead. A skill's own versions (SkillVersion) are
# left out for the same reason: each follows from a version of a file in it,
# which is already here, or from an archive, which is too.
#
# A host adds entries of its own (#extra_entries) from a module prepended
# through the :library_activity load hook, reading #library, #user and
# #reachable. It is asked for the window of time the core read for the page,
# so its entries fall where they belong among the core's, and paging by time
# neither skips nor repeats one.
class LibraryActivity
  PER_PAGE = 25

  # What a page asks of a host: at most `limit` entries, the newest of those
  # older than `before` (nil for the newest there are) and no older than
  # `after` (nil where the core has nothing older to say). A nil `limit` is
  # every one.
  Window = Data.define(:before, :after, :limit)

  # older_before: the time the next page starts before, nil on the last.
  Page = Data.define(:entries, :older_before)

  # A version's columns but the two that can be large: a feed reads neither
  # a file's payload nor its diff, only whether there is one.
  VERSION_HEAVY_COLUMNS = %w[payload diff].freeze

  def self.for(user, library) = new(user, library)

  def initialize(user, library)
    @user = user
    @library = library
  end

  attr_reader :user, :library

  def reachable = @reachable ||= ReachableLibraries.for(user)

  # The page of entries older than `before`, or the newest. One more than the
  # page holds is read from each source, which says whether there is another.
  def page(before: nil, limit: PER_PAGE)
    own = newest_first(versions(before, limit + 1) + events(before, limit + 1)).first(limit + 1)
    window = Window.new(before: before, after: (own.last.at if own.size > limit), limit: limit + 1)
    found = newest_first(own + extra_entries(window))
    return Page.new(entries: with_subjects(found), older_before: nil) if found.size <= limit

    entries = whole_moments(found.first(limit), found[limit]).presence || moment(found[limit].at)
    Page.new(entries: with_subjects(entries), older_before: entries.last.at)
  end

  # A host's entries in the window. The core has none.
  def extra_entries(_window) = []

  private

  # Ties keep the order they were read in.
  def newest_first(entries) = entries.sort_by.with_index { |entry, index| [-entry.at.to_r, index] }

  # The next page starts strictly before the time this one ends at, so a page
  # never ends between two entries of one moment: where the first one left
  # out shares the last one's time, that moment goes to the next page whole.
  def whole_moments(entries, next_entry)
    entries.reject { |entry| entry.at == next_entry.at }
  end

  # Every entry of one moment, for a page it fills alone: however many share
  # it, the next page starts before it. A time is kept to the microsecond.
  def moment(at)
    before = at + Rational(1, 1_000_000)
    own = versions(before, nil, after: at) + events(before, nil, after: at)
    newest_first(own + extra_entries(Window.new(before: before, after: at, limit: nil)))
  end

  # The entries with the file or folder each of the core's is about, loaded
  # with its path by one query that is also the reach. One no longer reached
  # since the entry was read is left out. A host's entries are its own.
  def with_subjects(entries)
    rows = entries.filter_map { row_of(it) }
    items = reachable.content_items.where(id: rows.filter_map(&:content_item_id))
      .eager_load(:folder, :library).index_by(&:id)
    folders = reachable.folders.where(id: rows.grep(LibraryEvent).filter_map(&:folder_id))
      .eager_load(:library).index_by(&:id)

    entries.select do |entry|
      row = row_of(entry)
      next true unless row

      name, subject = row.content_item_id ? [:content_item, items[row.content_item_id]] : [:folder, folders[row.folder_id]]
      row.association(name).target = subject if subject
      subject
    end
  end

  # The version or the event one of the core's entries draws.
  def row_of(entry)
    case entry
    when Activity::VersionRowComponent then entry.version
    when Activity::EventRowComponent then entry.event
    end
  end

  def versions(before, limit, after: nil)
    columns = ContentVersion.column_names - VERSION_HEAVY_COLUMNS
    scope = ContentVersion.in_history.where(content_item_id: reachable_item_ids)
    scope = scope.where.not(source: "git").or(scope.where(content_item_id: outside_reachable_mirrors))
      .select(*columns, "(diff IS NOT NULL AND diff <> '') AS has_diff")
      .preload(*ContentVersion.history_preloads)
    newest(scope, before, limit, after).map { |version| Activity::VersionRowComponent.new(version: version) }
  end

  def events(before, limit, after: nil)
    here = LibraryEvent.where(library_id: library.id)
    folder_ids = reachable.folders.where(library_id: library.id).select(:id)
    scope = here.where(content_item_id: reachable_item_ids).or(here.where(folder_id: folder_ids))
      .preload(*LibraryEvent.feed_preloads)
    whole = reachable.whole?(library)
    newest(scope, before, limit, after).map { |event| Activity::EventRowComponent.new(event: event, whole: whole) }
  end

  def reachable_item_ids = reachable.content_items.where(library_id: library.id).select(:id)

  # The files the person reaches outside every mirror whose sync they see:
  # under a mirror root they do not reach, or none at all.
  def outside_reachable_mirrors
    return ContentItem.none if reachable.whole?(library)

    roots = reachable.folders.where(library_id: library.id).git_backed.select(:path)
    under = library.folders.where(<<~SQL.squish)
      EXISTS (SELECT 1 FROM (#{roots.to_sql}) roots
        WHERE folders.path = roots.path OR starts_with(folders.path, roots.path || '/'))
    SQL
    items = reachable.content_items.where(library_id: library.id)
    items.where.not(folder_id: under.select(:id)).or(items.where(folder_id: nil)).select(:id)
  end

  def newest(scope, before, limit, after = nil)
    scope = scope.where(created_at: ...before) if before
    scope = scope.where(created_at: after..) if after
    scope.order(created_at: :desc, id: :desc).limit(limit).to_a
  end

  ActiveSupport.run_load_hooks(:library_activity, self)
end
