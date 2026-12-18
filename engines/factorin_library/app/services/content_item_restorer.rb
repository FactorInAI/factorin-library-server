# Rolls a file back: a new version carrying an earlier one's payload, which
# records the version it rolled back to, so history only grows. Every surface
# that rolls a file back calls this, and a folder put back to a point in time
# (FolderRestorer) calls it for each file.
class ContentItemRestorer
  RollbackError = Class.new(StandardError)

  # base_version: the version the writer read, when it says (VersionGuard).
  # message: what the rollback is for, kept beside the version it writes.
  # attribution: the host's account of the writer beyond the user, passed to
  # the version unread (ContentVersion.attribution_columns).
  # broadcast: false when this is one step of a larger restore that announces
  # the change itself, once its own transaction has committed.
  def self.call(content_item:, target_version_number:, user: nil, base_version: nil, message: nil, attribution: nil,
    broadcast: true)
    new(content_item: content_item, target_version_number: target_version_number, user: user,
      base_version: base_version, message: message, attribution: attribution, broadcast: broadcast).call
  end

  def initialize(content_item:, target_version_number:, user: nil, base_version: nil, message: nil, attribution: nil,
    broadcast: true)
    @broadcast = broadcast
    @content_item = content_item
    @target_version_number = target_version_number.to_i
    @user = user
    @base_version = base_version
    @message = message
    @attribution = attribution
  end

  def call
    RoleGuard.authorize!(@content_item.library, :roll_back, actor: @user, record: @content_item)
    assert_rollbackable!(@content_item)

    target = @content_item.versions.find_by(version_number: @target_version_number)
    raise RollbackError, "Target version v#{@target_version_number} not found" unless target

    # Under a mirror the host writes back, a rollback is a write to its
    # repository like any other (MirrorReadOnly.write).
    new_version = MirrorReadOnly.write(of: @content_item, user: @user, source: "rollback", attribution: @attribution,
      message: @message) { roll_back_to!(target) }

    LibraryChanges.item_changed(content_item: @content_item) if @broadcast
    new_version
  end

  private

  def roll_back_to!(target)
    ContentItem.transaction do
      # The file as the write holds it, and everything is asked again of
      # that row: since the caller read the item it may have been archived
      # (which leaves its version number as it was, so a base version would
      # still match), or moved out of the writer's reach or into a mirror.
      item = VersionGuard.held.find(@content_item.id)
      raise RollbackError, "#{item.name} has been removed, so it cannot be rolled back" if item.is_archived?
      RoleGuard.authorize!(item.library, :roll_back, actor: @user, record: item)
      assert_rollbackable!(item)
      # And into a mirror whose writer this write did not open: nothing is
      # written there that its repository is not given.
      MirrorReadOnly.assert_writable!(item)
      VersionGuard.hold!(item, @base_version)
      current = item.current_version
      if current && current.version_number == target.version_number
        raise RollbackError, "Cannot roll back to the current version"
      end

      new_version = ContentVersion.create!(
        content_item: item,
        version_number: item.next_version_number,
        payload: deep_dup(target.payload),
        schema_version: target.schema_version,
        source: "rollback",
        user: @user,
        message: @message,
        **ContentVersion.attribution_columns(@attribution),
        rollback_content_version_id: target.id,
        rollback_version_number: target.version_number,
        # Preserve copy provenance so a rollback never severs the link to the
        # origin the item was copied/synced from. Carry the origin columns from
        # the *target* (gated on origin_content_item_id): the new version
        # reproduces the target's payload, so its origin pointer must match the
        # origin version that produced that payload, not whatever the current
        # version has synced up to since.
        **ContentVersion.carried_origin(target)
      )
      item.rebuild_index!
      new_version
    end
  end

  def assert_rollbackable!(item)
    return if item.rollbackable?

    raise RollbackError, "This file is synced from a repository and cannot be rolled back here; move the mirror's ref instead"
  end

  def deep_dup(value)
    case value
    when Hash
      value.each_with_object({}) { |(k, v), h| h[k] = deep_dup(v) }
    when Array
      value.map { |v| deep_dup(v) }
    else
      value.duplicable? ? value.dup : value
    end
  end
end
