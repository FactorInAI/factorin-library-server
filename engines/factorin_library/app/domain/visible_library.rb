# frozen_string_literal: true

# What one person sees where, inside one library: the single projection every
# tree is drawn from.
#
# A library has one namespace, and every address in it is an absolute path
# from the library root. Every surface a host serves and a link inside a note
# all read that same string, so a file has one path and every surface must
# show it — which means a tree has to be able to draw a folder it will not
# open. ReachableLibraries says *which* libraries a person reaches;
# ContentAccess says *what may I do with this record*; this says *what is
# where* inside one library, once, for every tree a host draws
# (LibraryFolderTreeBuilder among them).
#
# Three sets, and three rules that are the whole design:
#
# 1. An access source contributes readable folders and nothing else. A
#    membership from viewer up contributes the library; a grant contributes a
#    folder and its subtree (ReachableLibraries#folders is where those are
#    written, and the only place a new kind of access ever is).
# 2. A passage is derived, never granted: the ancestors of the readable set
#    that are not themselves readable. No source writes an ancestor rule, so
#    no source can forget one.
# 3. Files come from readable folders only. A passage is a different kind of
#    node that structurally cannot carry a file — it reveals exactly what the
#    path already reveals, its own name, and not its other children, its
#    files, a count, a size or a timestamp.
#
# For a member from viewer up the readable set is the library and the passage
# set is empty, at no cost beyond the query the tree ran anyway. A custom
# member's readable set is their granted subtrees, hung under passages.
#
# The write half comes from the same effective role (EffectiveRole): a member
# whose library role writes writes everywhere, and anyone else writes in the
# folders a grant opens to them.
#
# A plain domain object beside its two siblings: it answers questions and
# changes nothing.
class VisibleLibrary
  def self.for(user, library) = new(user, library)

  def initialize(user, library)
    @user = user
    @library = library
    @reachable = ReachableLibraries.for(user)
  end

  attr_reader :user, :library

  def member? = !role.nil?

  # The member's rung in the library as a whole (LibraryRole), nil for
  # somebody who is not a member.
  def role
    return @role if defined?(@role)
    @role = LibraryRole.for(user, library)
  end

  # A view of the whole library: nothing is a passage, and nothing below the
  # root is hidden from the tree. Every member's but a custom member's.
  def whole? = !!role&.whole?

  # Every folder the person may open: the whole library, or for a custom
  # member the granted subtrees.
  def readable_folders
    return active_folders if whole?

    active_folders.merge(@reachable.folders)
  end

  # The folders drawn only so a readable one hangs where its path says it
  # does. folders.path is cached and indexed on (library_id, lower(path)), so
  # the ancestors of the readable set are its paths' prefixes: one IN query,
  # no recursive walk, bounded by depth × the number of readable roots.
  def passage_folders
    return Folder.none if whole?

    prefixes = readable_roots.pluck(:path).flat_map { |path| ancestor_prefixes(path) }.uniq
    return Folder.none if prefixes.empty?

    active_folders.where("lower(folders.path) IN (?)", prefixes.map(&:downcase))
      .where.not(id: readable_folders.select(:id))
  end

  # Readable and passage folders together: every folder a tree draws.
  def visible_folders
    return active_folders if whole?

    active_folders.where(id: readable_folders.select(:id)).or(active_folders.where(id: passage_folders.select(:id)))
  end

  def readable_folder_ids = @readable_folder_ids ||= whole? ? nil : readable_folders.pluck(:id).to_set

  def passage_folder_ids = @passage_folder_ids ||= whole? ? Set.new : passage_folders.pluck(:id).to_set

  def readable?(folder) = whole? || readable_folder_ids.include?(folder.id)

  def passage?(folder) = passage_folder_ids.include?(folder.id)

  # Every content item the person may read in this library. An item is
  # readable through its folder, never through a passage; an item at the
  # library root is a whole member's.
  def content_items
    return ContentItem.where(library_id: library.id) if whole?

    @reachable.content_items.where(library_id: library.id)
  end

  # The write half, as the tree draws it: nil for a member whose library role
  # writes, who writes wherever ContentAccess lets them, and otherwise the
  # folders a grant lets them write in — none in a library that is read-only
  # (Library#read_only?).
  def writable_root_ids = @reachable.tree_writable_root_ids(library)

  # Whether the person writes anywhere in the library: through their library
  # role, or through a grant on some folder.
  def writes_somewhere?
    return false if library.read_only?

    roots = writable_root_ids
    roots.nil? || roots.any?
  end

  # The folders a picker offers this person as a destination, path-ordered:
  # the library for a member whose role writes, and for anyone else the
  # folders a grant lets them write in, with what is under them — never the
  # name of anything else. ContentAccess is still the authorization at the
  # destination on every surface; this is what is offered, not what is
  # allowed.
  def writable_folders
    scope = writable_root_ids.nil? ? active_folders : @reachable.writable_folders(library)
    scope.order(:path)
  end

  private

  def active_folders = Folder.active.where(library_id: library.id)

  # The tops of the readable forest: readable folders whose parent is not. A
  # readable folder at the library root has nothing above it.
  def readable_roots
    readable_folders.where.not(parent_id: nil).where.not(parent_id: readable_folders.select(:id))
  end

  def ancestor_prefixes(path)
    segments = path.split("/")
    (1...segments.size).map { |depth| segments.first(depth).join("/") }
  end
end
