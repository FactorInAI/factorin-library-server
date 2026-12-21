# frozen_string_literal: true

# When a file was written, as opposed to when it arrived in the library.
#
# Most libraries arrive in bulk, and every write path stamps its rows with the
# time it ran, so created_at says when a file came here and nothing about when
# it was written. Where something outside the library knew that, it is kept
# beside the row: ContentItem#written_at for when the file was first written,
# ContentVersion#written_at for when that version was. Nil means the library
# knows nothing older than the row, and every reader takes
# `written_at || created_at` (ContentItem#written_on, ContentVersion#written_on).
#
# The sources, the first that knows winning:
#
#   1. the file's own frontmatter (created, updated, date), read on every
#      save whatever the surface (.project!)
#   2. our own export's manifest, which carries each file's dates
#      (LibraryExporter, LibraryImporter)
#   3. a mirror's git history: the first commit to touch a path and the last
#      (GitRemote.file_dates)
#   4. the modified time an upload sent with each file, or a ZIP entry's
#      (FolderUploader.stage!)
#
# 2 to 4 reach the row through the write itself: a kind's manager takes
# `written:`, a Dates, and ContentTreeMaterializer hands each file its own.
#
# A plain domain object beside its siblings: it answers and records, and
# decides nothing about access.
module WrittenAt
  # When a file was first written and when its current bytes were. Either may
  # be nil.
  Dates = Data.define(:first, :last) do
    def self.at(time) = new(first: time, last: time)

    def present? = !first.nil? || !last.nil?
  end

  # The frontmatter keys a file states its dates in: when it was first
  # written, then when it was last changed. `date` is both where nothing more
  # specific is given, as a static site generator reads it.
  CREATED_KEYS = %w[created date].freeze
  UPDATED_KEYS = %w[updated date].freeze

  # The earliest time taken as a real one: a ZIP tool that writes no time
  # writes 1980, and a filesystem that lost one says 1970.
  EARLIEST = Time.utc(1981, 1, 1)

  module_function

  # `value` as a time a file may have been written at, or nil: a Time, a Date
  # (midnight UTC), a DateTime or an ISO 8601 string, neither before EARLIEST
  # nor in the future.
  def clean(value)
    time =
      case value
      when Time then value
      when DateTime then value.to_time
      when Date then Time.utc(value.year, value.month, value.day)
      when String then parse(value)
      end
    return nil if time.nil? || time < EARLIEST || time > Time.current

    time.utc
  end

  def parse(string)
    Time.iso8601(string.strip)
  rescue ArgumentError
    begin
      date = Date.iso8601(string.strip)
      Time.utc(date.year, date.month, date.day)
    rescue Date::Error
      nil
    end
  end

  # The dates a file's frontmatter states, as Dates.
  def from_frontmatter(frontmatter)
    return Dates.new(first: nil, last: nil) unless frontmatter.is_a?(Hash)

    keyed = frontmatter.transform_keys { it.to_s.downcase }
    Dates.new(
      first: CREATED_KEYS.lazy.filter_map { clean(keyed[it]) }.first,
      last: UPDATED_KEYS.lazy.filter_map { clean(keyed[it]) }.first
    )
  end

  # The dates a file's frontmatter states, written onto it: `created` onto
  # the file, and `updated` onto its current version when that version is
  # the one that says so (its first, or one that changed the date), since
  # a date left standing in the frontmatter says nothing about a later
  # edit. Run by the indexers on every save (ContentIndexerBase.project!), so
  # it holds for every surface a file is written through.
  #
  # A version a write folded into is dated by the fold (.fold_date), which
  # alone saw the bytes it replaced, and is left as the fold dated it.
  #
  # Both are facts about the row rather than changes to it, so they are
  # recorded in place: the version's through update_columns, the one way past
  # its append-only guard for a column that is not its content.
  def project!(item)
    return if item.kind == "attachment"

    version = item.current_version or return
    dates = from_frontmatter(item.to_facade.frontmatter)
    item.update_columns(written_at: dates.first) if dates.first && item.written_at != dates.first
    return unless dates.last && version.written_at != dates.last
    return if folded?(version)
    return unless stated_by?(item, version, dates.last)

    version.update_columns(written_at: dates.last)
  end

  # The date a fold gives the version it folds into: the date the folding
  # write states, where it differs from the one the version stated before
  # the fold, else the fold's own time `at`, since a date left standing says
  # nothing about the write that folded. Read before the fold replaces the
  # version's bytes.
  def fold_date(item, version, payload, at)
    return at if item.kind == "attachment"

    stated = stated_in(item, payload)
    (stated && stated != stated_in(item, version.payload)) ? stated : at
  end

  # Whether a fold dated `version` to its own time (.fold_date).
  def folded?(version) = version.written_at.present? && version.written_at == version.created_at

  # Whether `version` is the one whose frontmatter set `last`: the file's
  # first version, or one whose predecessor said otherwise.
  def stated_by?(item, version, last)
    previous = item.content_versions.where("version_number < ?", version.version_number)
      .order(version_number: :desc).first
    return true if previous.nil?

    stated_in(item, previous.payload) != last
  end

  # When `payload`'s frontmatter says its bytes were last changed.
  def stated_in(item, payload)
    from_frontmatter(item.to_facade(version: ContentVersion.new(content_item: item, payload: payload)).frontmatter).last
  end
end
