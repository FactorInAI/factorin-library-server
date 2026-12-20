# frozen_string_literal: true

# The libraries one person can reach, defined once.
#
# Every surface that lists or opens a library asks here rather than spelling
# out its own query, so they all agree on who can reach what.
#
# A library is reached through a membership, and through nothing else. What
# the membership reaches inside it is its role's answer: any rung from viewer
# up reaches the whole library, and a custom member reaches the folders their
# grants name, with everything under them (LibraryGrant). So #folders and
# #content_items hold all of a whole member's library and only the granted
# subtrees of a custom member's. What a person may do with one row inside a
# library is ContentAccess's question; the two agree because both read
# memberships and their grants, and nothing else.
#
# A plain domain object beside ContentKind, not a service: it answers questions
# and changes nothing.
class ReachableLibraries
  # The person cannot reach the library they named. A RecordNotFound so the MCP
  # tools surface it as recoverable text — the model can pick from the list the
  # message carries — and the web answers its 404.
  class NotAMemberError < ActiveRecord::RecordNotFound; end

  def self.for(user) = new(user)

  def initialize(user)
    @user = user
  end

  attr_reader :user

  # A `select(:id)` subquery, never a pluck: pluck executes immediately, costing
  # a round trip on every request that referenced the scope — including ones
  # that never went on to read a row — and inlines the id set as a literal IN
  # list. select(:id) defers it into the one statement Postgres runs anyway,
  # which matters most to a caller that scopes a large listing through it.
  def ids = member_ids

  # Every library the person is a member of, at any rung.
  def member_ids = user.libraries.select(:id)

  # The libraries reached whole: a membership at any rung but custom.
  def whole_ids = memberships.where.not(role: LibraryRole::CUSTOM).select(:library_id)

  # In the order a host sorts its libraries (Library.sorted).
  def libraries = Library.where(id: ids).sorted

  def member?(library) = user.libraries.exists?(id: library.id)

  # Whether the person reaches the whole library, rather than the folders
  # their grants name: a member at any rung but custom.
  def whole?(library) = !!LibraryRole.for(user, library)&.whole?

  # Whether the library is on this person's shelf at all, which is whether
  # they are a member of it.
  def reaches?(library) = member?(library)

  # The same narrowing for a kind index (NoteIndex, PromptIndex, SkillIndex,
  # AttachmentIndex): a whole member's rows are the library's, a custom
  # member's are the rows whose item — or, for a skill, whose folder
  # (`by: :folder_id`) — is in #content_items or #folders. The library home,
  # the kind index pages and the tag pages all list through this, so none of
  # them can count a row the person cannot open.
  def index_rows(index_scope, library, by: :content_item_id)
    return index_scope if whole?(library)

    reachable = (by == :folder_id) ? folders : content_items
    index_scope.where(by => reachable.where(library_id: library.id).select(:id))
  end

  # The write half of the same narrowing, as the sidebar tree builder's
  # `writable_root_ids`: nil for a member whose library role writes, who
  # writes wherever ContentAccess lets them; otherwise the folders a grant
  # lets them write in — none for a plain Viewer, and none while the host has
  # closed the library to writes (Library#read_only?). ContentAccess is the rule; this is the same answer worked out once
  # for a whole tree rather than asked per node.
  def tree_writable_root_ids(library)
    effective = EffectiveRole.for(user, library)
    return nil if effective.library_role&.permits?(:edit)
    return [] if library.read_only?

    effective.granted_folder_ids(:edit)
  end

  # The folders of one library a grant lets the person file things into: each
  # folder granted at a role that writes, and everything under it; none while
  # the library is closed to writes. A member whose library role writes is answered by
  # ContentAccess, per folder, and is not asked here.
  def writable_folders(library)
    root_ids = tree_writable_root_ids(library) || []
    Folder.active.where(library_id: library.id).where(<<~SQL.squish, root_ids)
      EXISTS (
        SELECT 1 FROM folders granted
        WHERE granted.id IN (?)
          AND (folders.id = granted.id OR left(folders.path, length(granted.path) + 1) = granted.path || '/')
      )
    SQL
  end

  # Every folder the person can read, across every library: all of a library
  # they reach whole, and in any other the granted folders with everything
  # under them. This is the one place an access source contributes what it
  # reaches; what a tree draws above these — the passages leading to them —
  # VisibleLibrary derives, and no source writes.
  #
  # What is under a granted folder is walked by parent, as EffectiveRole walks
  # up, and never read off the cached paths: archived folders are in the
  # answer, and one can share its path with the live folder that has taken its
  # name since.
  def folders
    Folder.where(library_id: whole_ids)
      .or(Folder.where(<<~SQL.squish, user.id))
        folders.id IN (
          WITH RECURSIVE granted AS (
            SELECT library_grants.folder_id AS id FROM library_grants
            INNER JOIN library_memberships ON library_memberships.id = library_grants.library_membership_id
            WHERE library_memberships.user_id = ?
            UNION
            SELECT below.id FROM folders below INNER JOIN granted ON below.parent_id = granted.id
          )
          SELECT id FROM granted
        )
      SQL
  end

  # Every content item the person can read. An item at a library root has no
  # folder, so it is a whole member's and never a custom member's.
  def content_items
    ContentItem.where(library_id: whole_ids)
      .or(ContentItem.where(library_id: member_ids, folder_id: folders.select(:id)))
  end

  # The library with this slug, or a refusal that names what IS reachable —
  # which is the list a model needs to correct the call. It says why without
  # saying whether the named library exists: one that does but is not this
  # person's and one that never existed read the same. Without the why, an AI
  # app relays it as a library still waiting to be connected.
  def find!(slug)
    libraries.by_normalized_slug(slug).first ||
      raise(NotAMemberError, "No library named #{slug.inspect} is reachable with your credentials: " \
        "they reach only the libraries you are a member of. Reachable: #{describe}.")
  end

  # The library when exactly one is reachable, else nil. Most people are in
  # exactly one library, so this is what lets a tool call omit `library`.
  def one
    two = libraries.limit(2).to_a
    two.one? ? two.first : nil
  end

  # Whether the library as a whole can be written: the host has not closed it
  # (Library#read_only?) and the member's library role writes. A grant writes something narrower than a
  # library — one folder — and that is ContentAccess's answer about one row.
  # A Viewer is a member who writes nothing library-wide (LibraryRole), so the
  # surfaces that ask only this, such as MCP, go on to ask about the row.
  def writable?(library)
    return false if library.read_only?
    !!LibraryRole.for(user, library)&.permits?(:edit)
  end

  # The shelf: what a client is told at `initialize` and what
  # factorin_list_libraries refreshes. `granted` is what a grant adds to it:
  # for a custom member the folders that are all they reach, and for anyone
  # whose library role does not write, the folders a grant lets them write in
  # (#tree_writable_root_ids), which a model can only file into if it is told
  # their ids.
  def rows
    libraries.map do |library|
      writable = writable?(library)
      effective = EffectiveRole.for(user, library)
      {library: library, name: library.name, slug: library.slug, writable: writable,
       whole: effective.whole?,
       readable_folders: effective.whole? ? [] : granted_folders(library, effective.granted_folder_ids(:view)),
       writable_folders: (writable || library.read_only?) ? [] : granted_folders(library, effective.granted_folder_ids(:edit))}
    end
  end

  # One line per library, for the shelf and for refusals: the name a person
  # would recognize, the slug a tool call needs, and what of it can be read
  # and written.
  def lines
    rows.map do |row|
      access = if row[:writable]
        "read and write"
      elsif row[:whole]
        "read-only"
      else
        "only the folders granted to you: #{row[:readable_folders].map(&:path).join(", ").presence || "none yet"}"
      end
      row[:writable_folders].each do |folder|
        place = "#{folder.path} (folder_id: #{folder.id})"
        access += row[:whole] ? ", except the folder #{place}, which you can write in" : "; you can write in #{place}"
      end
      "#{row[:name]} (library: #{row[:slug]}, #{access})"
    end
  end

  def describe = lines.join("; ")

  private

  def memberships = LibraryMembership.where(user_id: user.id)

  def granted_folders(library, ids)
    ids.empty? ? [] : Folder.active.where(library_id: library.id, id: ids).order(:path).to_a
  end
end
