# frozen_string_literal: true

# Every write to a content item, for every kind.
#
# A note, a prompt and an attachment differ in one thing: what a version's
# payload holds. Everything around it — creating the row, the rename rule,
# the license rule, schema validation, the version, the index and
# the change announcement (LibraryChanges) — is written here once.
# A concrete service declares the four abstract methods below and supplies its
# payload through two hooks, `initial_payload_for` (create) and, for anything
# that is not a plain merge over the current payload, `next_payload_for`
# (update).
#
# Every operation takes item_id:, whatever the kind, so a caller that
# resolved the service from item.kind needs no dispatch.
module ContentItemManager
  # The mirror rule is MirrorReadOnly's, for both halves of the library, and
  # so is the way through it for a mirror the host writes back
  # (MirrorReadOnly.write, which every write below runs inside) — this
  # name is kept because it is what every caller and rescue already says.
  LocalEditsForbiddenError = MirrorReadOnly::Error

  module Base
    extend ActiveSupport::Concern

    class_methods do
      # ── Abstract interface — each service must declare these ───────────────

      def kind = raise(NotImplementedError, "#{name}.kind must be defined")

      def indexer_class = raise(NotImplementedError, "#{name}.indexer_class must be defined")

      def facade_class = raise(NotImplementedError, "#{name}.facade_class must be defined")

      def schema_class = raise(NotImplementedError, "#{name}.schema_class must be defined")

      # ── Shared primitives ──────────────────────────────────────────────────

      def reindex!(item) = indexer_class.apply!(item)

      def wrap(item) = facade_class.new(item)

      def assert_kind!(item)
        raise ArgumentError, "Expected #{kind}, got #{item.kind}" unless item.kind == kind
      end

      # The one read-only rule: nothing under a mirror is written locally.
      # `record` is a ContentItem being changed, or the Folder a new item would
      # land in — the two halves of the rule (MirrorReadOnly), and the mirror
      # root answers them differently. The place half asks it the same way.
      def assert_editable!(record, from_git_sync)
        if record.is_a?(Folder)
          MirrorReadOnly.assert_accepts!(record, from_git_sync: from_git_sync)
        else
          MirrorReadOnly.assert_writable!(record, from_git_sync: from_git_sync)
        end
      end

      # The role half of every write (RoleGuard), beside the mirror half
      # above, asked of the record written: the item changed, or the folder a
      # new one lands in (nil at the library root). A sync is the system's own
      # write and asks no role.
      def authorize_role!(library, action, user, from_git_sync, record: nil)
        RoleGuard.authorize!(library, action, actor: user, record: record) unless from_git_sync
      end

      # A change to the item `scope` finds, and to `into` when it lands in
      # another folder, made through MirrorReadOnly.write: under a mirror the
      # host writes back the change goes to the repository, and anywhere else
      # the block simply runs. The block never returns early: a `return`
      # would leave the writer before it had written.
      def writing_item(item_id, scope: ContentItem.active, into: nil, **written_by, &block)
        MirrorReadOnly.write(of: scope.find(item_id), into: into, **written_by, &block)
      end

      # Rename the item if the name is actually changing, and say whether it
      # did. Compared against the name the row will take rather than the one
      # submitted: a form posts a note's name without its .md and ContentItem
      # puts it back, so comparing raw would call every save a rename and
      # refresh the whole tree.
      def rename_if_changed!(item, name)
        return false unless renaming?(item, name)

        item.update!(name: name)
        true
      end

      def renaming?(item, name)
        name.present? && ContentItem.filename_for(item.kind, name) != item.name
      end

      # What a host has to redraw after an update (LibraryChanges). A rename
      # moves the node, so the tree is rebuilt; anything else leaves it where it
      # is and only the node itself changes. Every kind answers this the same way, because it is
      # a fact about the tree rather than about the payload.
      def broadcast_update(item, renamed:)
        if renamed
          LibraryChanges.tree_changed(library: item.library)
        else
          LibraryChanges.item_changed(content_item: item)
        end
      end

      # ── Payload hooks — the only thing a kind writes for itself ────────────

      # The payload version 1 carries. `item` is already persisted, so a hook
      # may derive from its id (an attachment's storage key does).
      def initial_payload_for(item:, **)
        raise NotImplementedError, "#{name}.initial_payload_for must be defined"
      end

      # What an update merges over the current payload. Kinds whose update is a
      # merge implement this; a kind whose update is something else entirely
      # overrides next_payload_for instead.
      def payload_updates_for(**)
        raise NotImplementedError, "#{name}.payload_updates_for must be defined"
      end

      # The payload the next version carries, or nil for an update with nothing
      # to version — which for most kinds never happens, because a merge over
      # the current payload always yields something (ContentVersion dedupes an
      # unchanged one by checksum).
      #
      # user: and attribution: are for the kinds whose payload depends on
      # whether the write coalesces; the generic path has no use for them.
      def next_payload_for(item:, source:, user: nil, attribution: nil, **)
        merged = item.current_payload.merge(payload_updates_for(**))
        merged.delete("user_frontmatter") if merged["user_frontmatter"].blank?
        merged
      end

      # ── Shared create! / update! ───────────────────────────────────────────

      # attribution: is the host's account of the writer beyond user and source,
      # passed to the version unread (ContentVersion.attribution_columns).
      #
      # broadcast: false when this is one step of a larger operation that will
      # refresh the tree itself — two refreshes for one change is a flicker, and
      # the inner one fires before the outer transaction has committed.
      #
      # written: when the file was written, where the caller knows it
      # (WrittenAt::Dates): the item takes the first, version 1 the last.
      def create!(library:, name:, user: nil, folder: nil,
        source: "editor", attribution: nil, message: nil,
        broadcast: true, from_git_sync: false, written: nil, **kind_attrs)
        authorize_role!(library, :create, user, from_git_sync, record: folder)
        result = MirrorReadOnly.write(into: folder, user: user, source: source, attribution: attribution,
          message: message, from_git_sync: from_git_sync) do
          assert_editable!(folder, from_git_sync) if folder
          ContentItem.transaction do
            item = ContentItem.create!(library: library, folder: folder, kind: kind, name: name,
              written_at: written&.first || written&.last)

            payload = initial_payload_for(item: item, **kind_attrs)
            schema_class.validate!(payload)
            ContentVersion.create!(
              content_item: item, version_number: 1, payload: payload,
              schema_version: schema_class::VERSION, source: source, user: user, message: message,
              written_at: written&.last || written&.first, **ContentVersion.attribution_columns(attribution)
            )
            reindex!(item)
            wrap(item)
          end
        end
        LibraryChanges.tree_changed(library: library) if broadcast
        result
      end

      # base_version: the version the writer read, when it says (VersionGuard):
      # a write over a newer one is refused, and nothing is written.
      # broadcast: false as on create!, for one step of a larger operation.
      # coalesce: false writes a version of its own where the source would
      # otherwise fold into the last one (LinkRewriter's repairs).
      # written: when the new bytes were written, where the caller knows it
      # (WrittenAt::Dates): the version takes the last.
      def update!(item_id:, user: nil, name: nil,
        source: "editor", attribution: nil, message: nil, from_git_sync: false, base_version: nil,
        broadcast: true, coalesce: true, written: nil, **kind_attrs)
        item = nil
        renamed = false
        result = writing_item(item_id, user: user, source: source, attribution: attribution, message: message,
          from_git_sync: from_git_sync) do
          ContentItem.transaction do
            # A rename takes its turn among the library's moves before it
            # holds the item (LinkRewriter.serialize!).
            unread = ContentItem.active.find(item_id)
            LinkRewriter.serialize!(unread.library_id) if renaming?(unread, name)
            # Held before anything is asked of it, so the role and the mirror
            # are asked where the file is now, not where a read before a move
            # found it.
            item = VersionGuard.held(ContentItem.active).find(item_id)
            assert_kind!(item)
            authorize_role!(item.library, :edit, user, from_git_sync, record: item)
            assert_editable!(item, from_git_sync)
            VersionGuard.hold!(item, base_version)
            # A link to the item names it: each is rewritten to the new
            # name, and in the item itself by this save (LinkRewriter#own_body).
            rewriter = nil
            renamed = if renaming?(item, name)
              rewriter = LinkRewriter.new(item, user: user, source: source, attribution: attribution, own: true)
              rewriter.around { rename_if_changed!(item, name) }
            else
              false
            end

            payload = next_payload_for(
              item: item, source: source, user: user, attribution: attribution, **kind_attrs
            )
            payload = payload.merge("body" => rewriter.own_body(payload["body"])) if rewriter && payload&.key?("body")
            if payload
              schema_class.validate!(payload)
              ContentVersion.coalesce_or_create!(
                item: item, payload: payload, schema_version: schema_class::VERSION,
                # A rename is a version of its own: the body #own_body
                # repaired is not one a writer holding the last version read.
                source: source, user: user, attribution: attribution, message: message, coalesce: coalesce && !renamed,
                written_at: written&.last
              )
            end

            reindex!(item)
            wrap(item)
          end
        end
        # Once whatever transaction the caller wrapped this in has committed
        # (at once, when there is none), so nothing is announced that a
        # rollback further out takes back.
        ActiveRecord.after_all_transactions_commit { broadcast_update(item, renamed: renamed) } if broadcast
        result
      end

      # ── Shared complete operations ─────────────────────────────────────────
      # Every service takes item_id: — the same name whatever the kind, so a
      # caller that resolved the service from item.kind needs no dispatch.

      # broadcast: false when this is one step of a larger operation that
      # announces the change itself, once its own transaction has committed.
      #
      # source:, attribution:, message: who the archive is by, as a write's
      # are. An archive writes no version, so its record is a LibraryEvent, and
      # a mirror's writer reads them too (MirrorReadOnly.write).
      def archive!(item_id:, user: nil, base_version: nil, broadcast: true, source: nil, attribution: nil, message: nil)
        item = nil
        writing_item(item_id, scope: ContentItem, user: user, source: source, attribution: attribution, message: message) do
          ContentItem.transaction do
            item = VersionGuard.held.find(item_id)
            assert_kind!(item)
            authorize_role!(item.library, :archive, user, false, record: item)
            assert_editable!(item, false)
            VersionGuard.hold!(item, base_version)
            item.update!(is_archived: true)
            if item.saved_change_to_is_archived?
              LibraryEvent.record!("archived", item, user: user, source: source, attribution: attribution)
            end
            reindex!(item)
          end
        end
        LibraryChanges.item_removed(content_item: item) if item && broadcast
      end

      def destroy!(item_id:, from_git_sync: false)
        item = ContentItem.active.find(item_id)
        assert_kind!(item)
        authorize_role!(item.library, :delete, nil, from_git_sync, record: item)
        assert_editable!(item, from_git_sync)
        item.destroy!
      end

      # Move the item into another folder (nil = the library root). The name
      # travels with the item; sibling-collision and same-library rules are
      # enforced by ContentItem validations.
      #
      # broadcast: false as on create!, for one step of a larger operation.
      #
      # source:, attribution:, message: who the move is by, for a mirror's
      # writer, as #archive! takes them.
      def move_to_folder!(item_id:, folder:, user: nil, base_version: nil, broadcast: true,
        source: nil, attribution: nil, message: nil)
        item = nil
        result = writing_item(item_id, into: folder, user: user, source: source, attribution: attribution, message: message) do
          ContentItem.transaction do
            # A move takes its turn among the library's moves before it holds
            # the item (LinkRewriter.serialize!).
            unread = ContentItem.active.find(item_id)
            LinkRewriter.serialize!(unread.library_id) if unread.folder_id != folder&.id
            item = VersionGuard.held(ContentItem.active).find(item_id)
            assert_kind!(item)
            VersionGuard.hold!(item, base_version)

            if item.folder_id != folder&.id
              # Both ends: the item leaves a folder its mover may change, and
              # lands in one they may create in.
              authorize_role!(item.library, :move, user, false, record: item)
              authorize_role!(item.library, :create, user, false, record: folder)
              assert_editable!(item, false)
              assert_editable!(folder, false) if folder
              # A prompt's skill paths are relative to its folder, and a
              # link to the item, or a relative one in it, names a path.
              LinkRewriter.around(item, user: user, source: source, attribution: attribution) do
                RequirementPathRewriter.around(item, user: user) do
                  item.update!(folder: folder)
                  reindex!(item)
                end
              end
            end

            wrap(item)
          end
        end
        # Once whatever transaction the caller wrapped this in has committed,
        # as on update!.
        ActiveRecord.after_all_transactions_commit { LibraryChanges.tree_changed(library: item.library) } if item && broadcast
        result
      end
    end
  end
end
