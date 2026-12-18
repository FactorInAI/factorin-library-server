# What every *_index row can answer about itself without going back to the
# library.
#
# An index row is a flat denormalization of one library node, built so a
# listing can draw a page of rows without walking the folder tree. That is why
# `read_only?` cannot be Folder's: Folder#in_mirror? climbs the ancestor chain,
# which is one query per row on a page of them.
#
# It does not have to. Every extract_index already stamps
# `enclosing_mirror&.source.presence || "local"` (see Note#extract_index and
# its three siblings), so `source` *is* the mirror answer, carried down by the
# indexer at write time. "local" means no enclosing mirror; anything else names
# the mirror's provider.
module IndexRow
  extend ActiveSupport::Concern

  included do
    # The rows the library page and a kind's listing recap: what somebody
    # here made, not what a mirror materialized. A file belongs to one of two
    # containers or to the library itself, and only the library's own files
    # are listed as notes, prompts or attachments. A skill's files never reach
    # the table (ContentIndexerBase.skip?); a mirror's do, because the file
    # browser draws them from these rows and a search has to find them, so the
    # mirror half of the same rule is this scope over the `source` the indexer
    # stamped. A mirrored skill is not a file and stays in the skills section.
    scope :outside_mirrors, -> { where(source: "local") }
  end

  # See Folder#read_only?: the one word every surface uses for a mirrored
  # thing, so the tree, the dashboard and a listing all ask the same question.
  def read_only? = source.present? && source != "local"
end
