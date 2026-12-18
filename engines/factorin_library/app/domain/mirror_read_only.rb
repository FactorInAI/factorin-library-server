# frozen_string_literal: true

# The one rule about a mirror: nothing under it is written locally.
#
# A mirror's subtree is a read-only materialization of a repository
# (Folder#mirror?). A change made here is not merely unwanted — it is
# *silently temporary*, because the next sync overwrites it. So every writer
# asks this before it writes, and the sync itself is the one caller that says
# `from_git_sync: true` and gets through.
#
# A host may write a mirror's changes to its repository instead of refusing
# them (FactorinLibrary.config.mirror_writer). Then the rule still holds, the
# other way round: the change is made in the repository, and the rows here
# follow it. Every write service runs its change inside .write, which hands
# the change to the host's writer for each mirror it touches, and the
# assertions below pass for a mirror only while its writer is at work. A
# write that reaches a row without going through .write is refused, so a
# path nobody wrapped cannot leave the library showing what the repository
# does not have.
#
# It lives beside ContentKind and ReachableLibraries rather than inside a
# service because it is the same question for both halves of the library: a
# rule only the file half asks holds for a note and not for the folder
# holding it, and leaves a skill folder inside a mirror deletable. One
# definition, asked by the place half and the file half alike.
#
# Deleting is the case that matters most. A local edit is overwritten by
# the next sync, which is recoverable; an archive is not, because the sync
# cannot see the row it would restore — both entry points scope to
# `Folder.active` (SyncFolderJob, SyncMirrorsJob), so archiving a mirror root
# takes it out of reach of the only thing that could bring it back.
module MirrorReadOnly
  class Error < StandardError; end

  # Whether the host writes changes under `mirror` (a mirror's root folder)
  # to its repository. What a surface offers follows this
  # (Folder#read_only?); whether a write gets through follows .write.
  def self.written_back?(mirror)
    !!(mirror && FactorinLibrary.config.mirror_writer&.writes?(mirror))
  end

  # Runs a change that a write service is about to make, as the block.
  #
  # of:    the Folder or ContentItem changed, renamed, moved or archived.
  # into:  the folder something new lands in, or a row is moved to.
  # user, source, attribution, message: who the write is by, as the service
  #   was told (a version's own columns), which the writer records upstream.
  #
  # Where a mirror the host writes back stands over either, the host's writer
  # runs the block and puts what it changed in the repository; it raises to
  # refuse, and nothing is kept. A mirror's own root is the person's row, so
  # changing or archiving it is no change to its repository. Anywhere else,
  # and for the sync, the block simply runs. Re-entrant: a service called by
  # another inside one write joins it.
  #
  # One write is one mirror's. A change that reaches two written-back mirrors
  # (a row moved from one into the other, or a change in one that rewrites a
  # file in the other) would be two changes to two
  # repositories, and the first could be kept there when the second is
  # refused, which nothing here could undo. So it is refused before either
  # writer runs: copy the file into the other mirror, then remove it here.
  def self.write(of: nil, into: nil, user: nil, source: nil, attribution: nil, message: nil, from_git_sync: false, &block)
    return yield if from_git_sync

    mirrors = [(of.enclosing_mirror if of && !mirror_root?(of)), into&.enclosing_mirror].compact.uniq
    mirrors = mirrors.select { |mirror| written_back?(mirror) }
    if mirrors.size > 1 || (mirrors.any? { !open?(it) } && open_mirror_ids.any?)
      raise Error, "This change would be saved to two repositories, which cannot be done in one step. Nothing was changed. " \
        "To move a file between them, add it to the other folder, then remove it from this one."
    end

    mirror = mirrors.first
    return yield if mirror.nil? || open?(mirror)

    FactorinLibrary.config.mirror_writer.write(mirror, user: user, source: source, attribution: attribution, message: message) do
      opening(mirror, &block)
    end
  end

  # Whether a write to `record` can be part of the write now under way:
  # false where it would be saved to a repository whose writer is not the
  # one at work. That is a second repository (.write), and it is also the
  # first where no writer is at work: a writer opened for one such record
  # keeps its change in the repository once it returns, and nothing could
  # take it back out when a later one, or the change they all follow, is
  # refused. A service that follows one change with others it could leave
  # out asks this first, and leaves those out.
  def self.joinable?(record)
    mirror = record.enclosing_mirror
    !written_back?(mirror) || open?(mirror)
  end

  # Whether a writer is at work on `mirror` in this execution.
  def self.open?(mirror) = !!mirror && open_mirror_ids.include?(mirror.id)

  def self.opening(mirror)
    open_mirror_ids << mirror.id
    yield
  ensure
    open_mirror_ids.delete(mirror.id)
  end
  private_class_method :opening

  def self.open_mirror_ids
    ActiveSupport::IsolatedExecutionState[:factorin_open_mirror_ids] ||= []
  end
  private_class_method :open_mirror_ids

  def self.mirror_root?(record) = record.is_a?(Folder) && record.mirror?
  private_class_method :mirror_root?

  # A write to `record` itself: the Folder or ContentItem being renamed,
  # moved, rewritten, converted or archived. nil is the library root, which
  # is never a mirror.
  #
  # Both models answer #local_edits_forbidden? and #enclosing_mirror, which is
  # what lets one assertion serve a note, a folder and a skill. A mirror's own
  # root passes: its row is the person's (Folder#local_edits_forbidden?).
  def self.assert_writable!(record, from_git_sync: false)
    return if from_git_sync || record.nil?
    return unless record.local_edits_forbidden?
    return if open?(record.enclosing_mirror)

    raise Error, message_for(record)
  end

  # Removing `folder`: refused inside a mirror, where the sync cannot restore
  # an archived row, and allowed at a mirror's own root, skill or not, which
  # is how a mirror is removed (Folder#removable_locally?).
  def self.assert_removable!(folder, from_git_sync: false)
    return if from_git_sync || folder.nil? || folder.removable_locally?
    return if open?(folder.enclosing_mirror)

    raise Error, message_for(folder)
  end

  # A write landing IN `folder`: a new file or folder created under it, or a
  # row moved into it. nil is the library root. This is the half the mirror
  # root refuses — its contents are the repository's whatever its own row is
  # (Folder#contents_mirrored?) — so a writer that makes something under a
  # folder asks this and not #assert_writable!.
  def self.assert_accepts!(folder, from_git_sync: false)
    return if from_git_sync || folder.nil?
    return unless folder.contents_mirrored?
    return if open?(folder.enclosing_mirror)

    raise Error, message_for(folder)
  end

  # A folder made on its own IN `parent`. Git keeps no empty folder, so
  # under a mirror whose changes go to its repository there is nothing to
  # write: a folder there comes with its first file, which is a folder made
  # inside a write (.write) that adds files to it.
  def self.assert_accepts_folder!(parent, from_git_sync: false)
    return if from_git_sync || parent.nil?

    mirror = parent.enclosing_mirror
    raise Error, "Add a file to create a folder here." if written_back?(mirror) && !open?(mirror)

    assert_accepts!(parent)
  end

  # Names the repository rather than saying "read-only", because the useful
  # half is where the bytes actually come from — the way to change them is a
  # commit upstream and a sync, and a message that does not say so leaves
  # somebody looking for a permission to grant.
  #
  # Under a mirror the host writes back, what is refused is a change its
  # repository cannot hold (a file's kind, say), and the message says that.
  def self.message_for(record)
    mirror = record.enclosing_mirror
    if written_back?(mirror)
      return "#{record.name} is saved to #{mirror.source_url}, which cannot hold this change. Make it in the repository."
    end

    "#{record.name} is synced from #{mirror&.source_url}; it is read-only here. " \
      "Change it in the repository and sync the mirror."
  end
end
