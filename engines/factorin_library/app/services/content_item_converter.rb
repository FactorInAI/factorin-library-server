# frozen_string_literal: true

# Changes a content item's kind in place. A note and a prompt are the same row
# with the same payload read two ways — a prompt just reads more keys out of it
# — so converting is a `kind` update plus an index rebuild, and converting back
# restores what was there. Nothing is copied and no version is written: the
# file on the drive does not change, only what the app calls it.
#
# Attachments are excluded: their payload points at object storage and has no
# body to interpret as either kind.
class ContentItemConverter
  CONVERTIBLE_KINDS = %w[note prompt].freeze

  class NotConvertibleError < StandardError; end

  class << self
    # Kinds `item` may become, excluding the one it already is. Empty for any
    # item that isn't convertible at all.
    def target_kinds_for(item)
      return [] unless convertible?(item)

      CONVERTIBLE_KINDS - [item.kind]
    end

    def convertible?(item)
      CONVERTIBLE_KINDS.include?(item&.kind)
    end

    # Returns the facade for the converted item, in its new kind. `user` is
    # the person converting it, whose role is asked (nil for the system).
    def convert!(item_id:, to_kind:, user: nil)
      to_kind = to_kind.to_s
      item = ContentItem.active.find(item_id)
      return item.to_facade if item.kind == to_kind

      # A conversion is a write like any other: a mirrored note turned into a
      # prompt would be turned back by the next sync, or worse, not.
      RoleGuard.authorize!(item.library, :convert, actor: user, record: item)
      MirrorReadOnly.assert_writable!(item)

      unless convertible?(item) && CONVERTIBLE_KINDS.include?(to_kind)
        raise NotConvertibleError, "Cannot convert a #{item.kind} to a #{to_kind}"
      end

      from_kind = item.kind
      result = ContentItem.transaction do
        item.update!(kind: to_kind)
        # The old index row is keyed by content_item_id in a table the new kind
        # never reads, so it has to go before the new one is built — otherwise
        # the item shows up twice in the file tree.
        index_class_for(from_kind).where(content_item_id: item.id).destroy_all
        indexer_for(to_kind).apply!(item)
        item.to_facade
      end
      # The item moved between index tables, which is the tree's shape.
      LibraryChanges.tree_changed(library: item.library)
      result
    end

    private

    # Both kinds are checked against CONVERTIBLE_KINDS before convert! gets
    # here, and ContentItem.kind_class resolves only names held in ContentKind.
    def index_class_for(kind)
      ContentItem.kind_class(kind, :index_class)
    end

    def indexer_for(kind)
      ContentItem.kind_class(kind, :indexer_class)
    end
  end
end
