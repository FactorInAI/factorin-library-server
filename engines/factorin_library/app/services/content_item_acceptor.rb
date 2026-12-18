# frozen_string_literal: true

# "Yes, keep it." — the other half of accepting an agent's work by default.
#
# An agent's edit to a note lands immediately, because that is cheap and entirely
# reversible. What makes it safe is that it stays marked until somebody says
# otherwise. This is somebody saying otherwise: the mark clears, the version
# stays, and the history records who cleared it and when.
#
# Rejecting has no service of its own — it is a rollback, which the library
# already does append-only (ContentItemRestorer). Restoring the previous
# version writes a new one with no agent behind it, so the mark clears itself
# without anything having to be reset.
#
# Whether an agent wrote a version is the version's to say
# (ContentVersion#awaiting_acceptance?): a host that attributes versions to
# writers of its own answers through its attribution. Nothing here names one.
class ContentItemAcceptor
  class NotAwaitingAcceptance < StandardError; end

  class << self
    def accept!(item_id:, user: nil)
      item = ContentItem.active.find(item_id)
      RoleGuard.authorize!(item.library, :edit, actor: user, record: item)
      version = item.current_version

      unless version&.awaiting_acceptance?
        raise NotAwaitingAcceptance, "#{item.name} has nothing waiting to be accepted."
      end

      awaiting_through(item, version).each { it.accept!(user: user) }
      item.rebuild_index!
      LibraryChanges.item_changed(content_item: item)
      item
    end

    private

    # The current version and every unreviewed one directly beneath it. Each
    # agent write can be a version of its own, so an edit pass by somebody's AI
    # app leaves a stack of them, and the file is what the person looked at — not
    # its newest write alone. Accepting only the top would leave the rest
    # marked in the history, under a file that reads as accepted.
    def awaiting_through(item, current)
      # Without the payloads: this reads a file's whole history at worst, and
      # the answer needs only who wrote each version and whether it was seen,
      # which is every other column, a host's attribution among them.
      item.content_versions.where(version_number: ..current.version_number)
        .select(*(ContentVersion.column_names - %w[payload diff]))
        .order(version_number: :desc).includes(:content_item)
        .take_while(&:awaiting_acceptance?)
    end
  end
end
