# frozen_string_literal: true

# The one rule about a stale write: a writer that says which version it read
# (`base_version`, the file's version number) writes only while that is still
# the current one.
#
# Every service that writes a file holds the file's row first (.hold!), inside
# the transaction that does the write, so the check and the write are one
# step: two writers that read the same version take turns on the row, and the
# second finds the first one's version there and is refused with nothing
# written. A writer that names no base is held in the same line and passes,
# which is what keeps it from landing between another writer's check and its
# write.
#
# A version number names a write, not its bytes. The surfaces that fold a
# burst of saves into one version (ContentVersion::COALESCE_WINDOWS) rewrite
# the current version under its number, so a fold after the read is not seen
# here; a writer holding that number still reads as current.
#
# A plain guard beside RoleGuard and MirrorReadOnly: a role says who may
# write, a mirror where, and this one over what.
module VersionGuard
  # Refused: the file moved on. Carries the version that is current now, so
  # each surface says who wrote it in its own words.
  class Stale < StandardError
    attr_reader :content_item, :current_version

    def initialize(content_item, current_version)
      @content_item = content_item
      @current_version = current_version
      super("Changed since you read it (#{VersionGuard.describe(current_version)}). Nothing was written. " \
        "Read it again and reapply your change.")
    end
  end

  # Held until the transaction ends, leaving the row's key alone: a version
  # being inserted for the item is not held up, only another writer here.
  LOCK = "FOR NO KEY UPDATE"

  module_function

  # The rows of `scope`, read under the hold: `VersionGuard.held.find(id)` is
  # the item as every write committed before this one left it, and stays so
  # until the transaction ends. What a writer asks about the file (where it
  # sits, whether it is archived, the role on it) it asks of this row, so a
  # move or an archive that landed after the caller's own read is not missed.
  def held(scope = ContentItem) = scope.lock(LOCK)

  # Holds `item`'s row until the surrounding transaction ends, and raises
  # Stale when `base_version` is given and is not the current version's
  # number. Called inside the write's own transaction.
  #
  # The current version is read past the query cache. A request that already
  # asked for it (to answer an ETag, to draw a page) would otherwise be
  # handed that answer again here, and a version another writer committed
  # since would pass as the one this writer read: the hold is a locking read,
  # which the cache neither serves nor is cleared by.
  def hold!(item, base_version = nil)
    held.find(item.id)
    base = number(base_version)
    return if base.nil?

    current = ContentVersion.uncached { item.content_versions.order(version_number: :desc).first }
    raise Stale.new(item, current) unless current&.version_number == base
  end

  # "now version 7, by Ada through Editor": the current version, who wrote it
  # and through what (ContentVersion#source_label, which a host names its own
  # surfaces and writers in).
  def describe(version)
    return "it has no version now" unless version

    by = version.user&.then { PersonNameHelper.of(it) }
    through = version.source_label if version.source.present?
    writer = [("by #{by}" if by), ("through #{through}" if through)].compact.join(" ")
    ["now version #{version.version_number}", writer.presence].compact.join(", ")
  end

  # A base version as a number, nil for none. A form posts a string.
  def number(base_version)
    return nil if base_version.blank?

    Integer(base_version.to_s, 10)
  rescue ArgumentError
    raise ArgumentError, "base_version must be a version number, as factorin_read returned it"
  end
end
