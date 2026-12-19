# frozen_string_literal: true

# Builds a neutral folder/file tree projecting a library — real
# Folder rows plus content items — into an OS-like navigation structure.
#
# Folders are real rows, so `name` and `display_name` are the same string —
# the folder's (or item's) stored name. There is no naming policy.
#
# Skills are Folder rows with kind "skill": the skill folder renders as one
# node whose children are its real subtree (SKILL.md, references/, …), built
# from content item rows rather than index rows.
#
# Neutral node contract (no routes, no UI fields):
#
# Folder node:
#   {type: :folder, name: "folder-name", display_name: "folder-name",
#    ref: {kind: "folder"|"skill"|"skill_folder"|"library", ...},
#    files: {read_only:, locked:, deletes:}, children: [...]}
#
# File node:
#   {type: :file, name: "file.md", display_name: "file.md",
#    object: <index row>, ref: {kind: "prompt"|"note"|"attachment", content_item_id: UUID, ...}}
#
# What the viewer may do to a file is its folder's answer, `files`, and the
# file carries none of its own: every file in a folder stands where the
# folder's insides stand, and a file's row is then the same for every viewer,
# which is what lets one drawing of it go to every open tree
# (LibraryTreeBroadcaster).
#
# Ordering: within every level, subfolders first then files, each sorted
# case-insensitively by name.
#
# A host adds keys of its own to a file's node and a skill's
# (#file_annotations, #skill_annotations) through the
# :library_folder_tree_builder load hook, which prepends a module over them.
# The core adds none.
class LibraryFolderTreeBuilder
  # The kinds a caller may ask for. The first three are ContentItem kinds; a
  # skill is a Folder, and is selectable because "where are my skills" is a
  # question about the tree, distinct from "what skills exist".
  FILE_KINDS = %w[note prompt attachment].freeze
  SELECTABLE_KINDS = (FILE_KINDS + %w[skill]).freeze

  # Ordered, so which tables load is a filter over a constant.
  INDEX_CLASSES = {"prompt" => PromptIndex, "note" => NoteIndex, "attachment" => AttachmentIndex}.freeze

  # @param library [Library, nil] The library to draw; nil draws nothing.
  # `view` is who is looking (VisibleLibrary), and it answers two separate
  # questions. What is drawn: nil, or a member's from viewer up, draws the
  # whole library; a custom member's narrows it to what their grants read,
  # hung where its path says — the ancestors on the way there are passage
  # nodes, which carry a name and nothing else. And what is written: a member
  # whose library role writes writes wherever a mirror lets them; anyone else
  # — a custom member in a narrowed tree, a Viewer in a whole one — writes
  # nothing except in and below the folders a grant opens to them. Neither
  # answer implies the other.
  def initialize(library: nil, kinds: nil, content_type: nil, min_bytes: nil, max_bytes: nil, view: nil)
    @library = library
    @view = view
    @writable_root_ids = view&.writable_root_ids&.to_set
    @deletable_root_ids = deletable_root_ids
    @kinds = normalize_kinds(kinds)
    @content_type = content_type.presence
    @min_bytes = min_bytes
    @max_bytes = max_bytes
  end

  def build
    return nil unless @library

    {
      type: :folder,
      name: @library.slug,
      display_name: @library.name,
      read_only: narrowed_writes?,
      locked: narrowed_writes?,
      # Said outright, as for every folder (#folder_node): a host that copies
      # every key it knows reads a root that left this one unsaid as an
      # explicit nil, "takes nothing", and offers no member anything new.
      accepts_children: !narrowed_writes?,
      ref: {kind: "library"},
      files: root_standing.to_h,
      children: children_of(nil, root_standing)
    }
  end

  # One file's node, as #build draws it: what redrawing a single row needs
  # (LibraryTreeBroadcaster), without walking the library. A file node says
  # nothing about who is looking, so this one is every viewer's. Nil for a
  # file the tree draws no row of its own for: one with no index row
  # (archived), or a file inside a skill, which is drawn as the skill's.
  def file_node_for(content_item)
    return nil if content_item.folder&.in_skill?

    index = content_item.index or return nil
    content_file_node(index, kind: content_item.kind)
  end

  # What the walk knows about where it stands, carried down rather than asked
  # per node (Folder#in_mirror? and EffectiveRole#on both climb the ancestor
  # chain, and the tree already knows where it is):
  #
  #   mirrored  a GitHub mirror stands at or above here (MirrorReadOnly).
  #   locked    the viewer's role does not write here: their library role does
  #             not, and no folder on the way down is granted to them at a
  #             role that does.
  #   deletes   the viewer's role reaches Delete here (archive is
  #             destructive): their library role, or a grant on the way down.
  #
  # A row is read-only for either of the first two reasons, and `locked` is
  # kept apart so the menu can say which. #to_h is a folder's `files`: the
  # standing every file directly in it has.
  Standing = Struct.new(:mirrored, :locked, :deletes) do
    def read_only = mirrored || locked

    def to_h = {read_only: read_only, locked: locked, deletes: deletes}
  end

  private

  # Entering a folder: a grant on it opens what the library role left closed.
  # A granted folder is an ordinary one, so the answer covers its own row as
  # well as what is under it. The mirror half is not decided here, because a
  # mirror's own row and its contents answer differently (#folder_node).
  def entering(folder, standing)
    Standing.new(
      standing.mirrored,
      standing.locked && !@writable_root_ids&.include?(folder.id),
      standing.deletes || @deletable_root_ids.include?(folder.id)
    )
  end

  # With nobody named as looking, the tree is drawn as a member's.
  def library_role_deletes? = @view.nil? || !!@view.role&.permits?(:archive)

  # Where the library's own root stands: no mirror above it, and the viewer's
  # library role.
  def root_standing = Standing.new(false, narrowed_writes?, library_role_deletes?)

  # Whether what is under `folder` is read-only because it is a mirror: one
  # whose changes the host writes to its repository is not (Folder#read_only?).
  def read_only_mirror?(folder) = folder.mirror? && !MirrorReadOnly.written_back?(folder)

  # The folders a grant lets the viewer delete in, when their library role
  # does not: the same grants the write half reads (EffectiveRole memoizes
  # them for the request), asked about a destructive action.
  def deletable_root_ids
    return Set.new if library_role_deletes? || @library.nil?

    EffectiveRole.for(@view.user, @library).granted_folder_ids(:archive).to_set
  end

  # nil means everything, and so does an empty array — a client omitting an
  # optional array parameter often sends [], and reading that as "nothing" would
  # answer an unfiltered question with an empty tree.
  def normalize_kinds(kinds)
    list = Array(kinds).map(&:to_s).uniq
    return nil if list.empty?

    unknown = list - SELECTABLE_KINDS
    raise ArgumentError, "unknown kind(s): #{unknown.join(", ")}" if unknown.any?

    list
  end

  # The viewer's library role does not write: read-only from the top, until
  # a folder granted to them at a role that writes opens it. True of a custom
  # member's narrowed tree and of a Viewer's whole one alike.
  def narrowed_writes? = !@writable_root_ids.nil?

  def filtering? = !@kinds.nil? || attachment_filters?

  # content_type and size live only on AttachmentIndex, so asking about either
  # is asking about attachments — narrowing to them is the answer to the
  # question rather than a surprise.
  def attachment_filters? = !(@content_type.nil? && @min_bytes.nil? && @max_bytes.nil?)

  def file_kinds
    @file_kinds ||= begin
      requested = @kinds ? @kinds & FILE_KINDS : FILE_KINDS
      attachment_filters? ? requested & ["attachment"] : requested
    end
  end

  def skills_requested? = @kinds.nil? ? !attachment_filters? : @kinds.include?("skill")

  # A folder with nothing left in it is noise, but only once something has been
  # filtered out. Unfiltered, an empty folder is a real place somebody made and
  # it stays.
  def prune_empty_folder? = filtering?

  def prune_empty_skill_folder? = filtering?

  def scope_ref
    {scope: "library", library_slug: @library.slug}
  end

  # ── Preloaded rows ────────────────────────────────────────────────────────

  # A narrowed tree: a custom member's, with passages. Any other member's
  # draws the library. This is about what is drawn and says nothing about
  # what is written (#narrowed_writes?).
  def narrowed? = !!@view && !@view.whole?

  def readable?(folder) = !narrowed? || @view.readable?(folder)

  def passage?(folder) = narrowed? && @view.passage?(folder)

  # Only live rows, which also prunes archived folders' subtrees: a live child
  # of an archived folder has no reachable parent node.
  # git_source is preloaded because every folder node asks whether it is a
  # mirror (see #folder_node): without it that is one query per folder, every
  # time a host draws the tree.
  def folders
    @folders ||= (narrowed? ? @view.visible_folders : Folder.active.where(library_id: @library.id))
      .includes(:git_source).to_a
  end

  # A narrowed tree's passages guarantee an unbroken chain from every readable
  # folder to the root, so nothing here should ever lack its parent. Hanging an
  # orphan from the top is the defensive fallback for the day something does,
  # rather than dropping it from the tree without a word.
  def folders_by_parent
    @folders_by_parent ||= begin
      ids = folders.to_set(&:id)
      folders.group_by { |folder| (narrowed? && !ids.include?(folder.parent_id)) ? nil : folder.parent_id }
    end
  end

  # Filtered at load, so asking for one kind costs one query rather than three
  # and a discard. Iterating the constant rather than the requested list keeps
  # the row order fixed: sort_by is not stable, so two same-named files of
  # different kinds in one folder would otherwise swap places under a filter.
  def index_rows_by_folder
    @index_rows_by_folder ||= INDEX_CLASSES
      # Not slice(*file_kinds): Hash#slice orders by its ARGUMENTS, so the rows
      # would come back in whatever order the caller happened to name the kinds.
      # select keeps the constant's order, which is what makes the output stable.
      .select { |kind, _| file_kinds.include?(kind) } # rubocop:disable Style/HashSlice
      .flat_map { |kind, index_class| rows_for(kind, index_class).map { |row| [kind, row] } }
      .group_by { |_, row| row.folder_id }
  end

  # The attachment filters ride in the WHERE, so narrowing costs no extra query
  # and no row we then throw away.
  # Files come from readable folders only: a passage is in `folders` and is
  # never in this list, which is what makes it structurally unable to carry a
  # file. IN never matches NULL, so a library-root item stays a whole
  # member's.
  def rows_for(kind, index_class)
    scope = index_class.active.where(library_id: @library.id)
    scope = scope.where(folder_id: readable_folder_ids) if narrowed?
    return scope unless kind == "attachment"

    scope = scope.where("content_type LIKE ?", "#{ActiveRecord::Base.sanitize_sql_like(@content_type)}%") if @content_type
    scope = scope.where(byte_size: @min_bytes..) if @min_bytes
    scope = scope.where(byte_size: ..@max_bytes) if @max_bytes
    scope
  end

  def readable_folder_ids
    @readable_folder_ids ||= folders.select { |folder| readable?(folder) }.map(&:id)
  end

  def skill_index_by_folder
    @skill_index_by_folder ||= SkillIndex.active.where(library_id: @library.id).index_by(&:folder_id)
  end

  # Content items inside skill subtrees, for rendering skill file nodes. One
  # query covering every skill in the library, not one per skill. Readable
  # folders only, as #rows_for: a skill on the way to a granted folder inside
  # it is a passage and lists no file of its own.
  def skill_subtree_items_by_folder
    @skill_subtree_items_by_folder ||= begin
      ids = file_kinds.empty? ? [] : folders.select(&:skill?).flat_map { |skill| subtree_folder_ids(skill) }
      ids &= readable_folder_ids if narrowed?
      if ids.empty?
        {}
      else
        scope = ContentItem.active.where(library_id: @library.id, folder_id: ids)
        scope = scope.where(kind: file_kinds) if filtering?
        scope.select(:id, :name, :kind, :folder_id).group_by(&:folder_id)
      end
    end
  end

  def subtree_folder_ids(folder)
    [folder.id] + (folders_by_parent[folder.id] || []).flat_map { |child| subtree_folder_ids(child) }
  end

  # ── Tree assembly ─────────────────────────────────────────────────────────

  def children_of(parent_id, standing)
    subfolders = (folders_by_parent[parent_id] || [])
      .sort_by { |folder| folder.name.downcase }
      .filter_map { |folder| folder_node(folder, standing) }

    files = (index_rows_by_folder[parent_id] || [])
      .sort_by { |_, row| row.name.to_s.downcase }
      .map { |kind, row| content_file_node(row, kind: kind) }

    subfolders + files
  end

  # `mirror_root` is the narrower question: is *this* folder the mirror, the
  # one whose page names the repository? Only it wears the badge, since the
  # same word on every folder inside would say one thing a dozen times about
  # one repository. `mirror_written_back` says which badge: whether the host
  # saves changes under the mirror to its repository.
  #
  # `read_only` is the row as the UI sees it: true under a mirror
  # (MirrorReadOnly) and wherever the viewer's role does not write (`locked`
  # says it is the latter). Propagated down the walk rather than asked per
  # node (Standing). What reads it: a host's menu, which stops offering
  # actions the service layer would refuse, and its drag-and-drop, which stops
  # offering a drop that cannot land.
  def folder_node(folder, standing)
    return passage_node(folder, standing) if passage?(folder)

    # A folder granted at a role that writes is an ordinary folder to its
    # holder inside: everything below it is theirs as far as that role goes.
    # Its own row is not: renaming, moving or deleting a folder is asked of
    # the folder holding it (ContentAccess::ON_ITSELF), so the row's delete
    # and drag keep the standing it was entered with.
    own = standing
    standing = entering(folder, standing)
    # What is INHERITED, not what this folder is: a skill that is itself the
    # mirror works its own answer out again, and handing it the mirror would
    # tell it one stood above it. That would make a mirrored skill's row
    # read-only, and a read-only row cannot be dragged — so a library whose
    # root holds mirrored skills would have rows there that do not move.
    return skill_folder_node(folder, standing, own) if folder.skill?

    inside = Standing.new(standing.mirrored || read_only_mirror?(folder), standing.locked, standing.deletes)
    children = children_of(folder.id, inside)
    # A folder earns its place by holding something the caller asked to see.
    return nil if prune_empty_folder? && children.empty?

    {
      type: :folder,
      name: folder.name,
      display_name: folder.name,
      # The mirror's own row is the person's — renamed, moved, deleted — so
      # it is read-only only if something above it is; what is under it, and
      # what may land in it, follow `inside` (Folder#local_edits_forbidden?
      # and #contents_mirrored?).
      read_only: standing.read_only,
      locked: standing.locked,
      deletes: own.deletes,
      moves: !own.read_only,
      accepts_children: !inside.read_only,
      mirror_root: folder.mirror?,
      mirror_written_back: folder.mirror? && !read_only_mirror?(folder),
      files: inside.to_h,
      ref: {
        kind: "folder",
        folder_id: folder.id,
        path: folder.path
      }.merge(scope_ref),
      children: children
    }
  end

  # A folder drawn only because a readable one is under it. It says its name,
  # which every URL and link on the way to that folder already says, and
  # nothing else: no files (none are loaded for it — #rows_for), no children
  # beyond the way through, no menu, nothing to drag or drop, and it opens no
  # page. A skill on the way is drawn this way too rather than as a skill,
  # whose node would carry its index row; what is readable beneath it is
  # still the skill's insides, and is drawn as such. Nothing is granted on a
  # passage, so it only carries a mirror down to what is.
  def passage_node(folder, standing)
    inside = Standing.new(standing.mirrored || read_only_mirror?(folder), standing.locked, standing.deletes)
    children = if folder.skill?
      skill_subtree_children(folder, "", {skill_id: folder.id, skill_path: folder.path}.merge(scope_ref), inside)
    else
      children_of(folder.id, inside)
    end
    return nil if prune_empty_folder? && children.empty?

    {
      type: :folder,
      name: folder.name,
      display_name: folder.name,
      passage: true,
      read_only: true,
      locked: true,
      accepts_children: false,
      mirror_root: false,
      files: inside.to_h,
      ref: {kind: "folder", folder_id: folder.id, path: folder.path}.merge(scope_ref),
      children: children
    }
  end

  def content_file_node(index, kind:)
    {
      type: :file,
      name: index.name.to_s,
      display_name: index.name.to_s,
      object: index,
      ref: {
        content_item_id: index.content_item_id,
        kind: kind
      }.merge(scope_ref)
    }.merge(file_annotations(index))
  end

  # What a host adds to a file's node, from its index row; nothing here. A
  # host prepends over it (see the class comment), and an override reads what
  # the walk already loaded or loads once per build, never once per node.
  def file_annotations(_index) = {}

  # What a host adds to a skill's node, from its folder; nothing here.
  def skill_annotations(_skill_folder) = {}

  # ── Skills ────────────────────────────────────────────────────────────────

  # `standing` is the skill folder's, already raised by a grant on it, and
  # `own` the one it was entered with, which its own row's delete and drag
  # keep (#folder_node).
  def skill_folder_node(skill_folder, standing, own = standing)
    inside = Standing.new(standing.mirrored || read_only_mirror?(skill_folder), standing.locked, standing.deletes)
    skill_ref = {skill_id: skill_folder.id, skill_path: skill_folder.path}.merge(scope_ref)
    children = skill_subtree_children(skill_folder, "", skill_ref, inside)
    # A skill earns its node by being asked for, or by still holding something
    # that matched. Dropping one that holds a match would hide the match.
    return nil if filtering? && !skills_requested? && children.empty?

    {
      type: :folder,
      name: skill_folder.name,
      display_name: skill_folder.name,
      object: skill_index_by_folder[skill_folder.id],
      # A skill root is a mirror root like any other (#folder_node says the
      # same): the person made the folder and pointed it at a repository, so
      # its name and its place are theirs, and a rename converges rather than
      # fights — SkillDiscovery forces the manifest's name FROM the folder's on
      # every sync. What LANDS in it is still the repository's, which is
      # accepts_children, and Folder#removable_locally? still lets it go.
      read_only: standing.read_only,
      locked: standing.locked,
      deletes: own.deletes,
      moves: !own.read_only,
      accepts_children: !inside.read_only,
      mirror_root: skill_folder.mirror?,
      mirror_written_back: skill_folder.mirror? && !read_only_mirror?(skill_folder),
      files: inside.to_h,
      ref: {kind: "skill"}.merge(skill_ref),
      children: children
    }.merge(skill_annotations(skill_folder))
  end

  # A skill's insides inherit the skill's own answer: a mirrored skill's files
  # and directories are the repository's just as the skill folder is. A
  # directory inside a skill is a folder like any other, so a grant on one
  # opens it the same way (#entering).
  def skill_subtree_children(folder, path_prefix, skill_ref, standing)
    subfolders = (folders_by_parent[folder.id] || [])
      .sort_by { |child| child.name.downcase }
      .filter_map do |child|
        within = passage?(child) ? standing : entering(child, standing)
        grandchildren = skill_subtree_children(child, "#{path_prefix}#{child.name}/", skill_ref, within)
        next if prune_empty_skill_folder? && grandchildren.empty?

        {
          type: :folder,
          name: child.name,
          display_name: child.name,
          full_path: "#{path_prefix}#{child.name}",
          read_only: passage?(child) || within.read_only,
          locked: passage?(child) || within.locked,
          deletes: within.deletes,
          files: within.to_h,
          ref: {kind: "skill_folder", subscope: "skill"}.merge(skill_ref),
          # The folder itself, which a skill_folder ref does not name: what
          # files dropped on it are uploaded into.
          folder_id: child.id,
          children: grandchildren
        }.tap { |node| node[:passage] = true if passage?(child) }
      end

    files = (skill_subtree_items_by_folder[folder.id] || [])
      .sort_by { |item| item.name.downcase }
      .map do |item|
        {
          type: :file,
          name: item.name,
          display_name: item.name,
          full_path: "#{path_prefix}#{item.name}",
          # `kind` stays "skill_file": a host may route its new-file and delete
          # paths off that string. The item's real kind rides alongside,
          # so a caller can tell a note from an attachment inside a skill.
          ref: {kind: "skill_file", item_kind: item.kind, subscope: "skill",
                content_item_id: item.id}.merge(skill_ref)
        }
      end

    subfolders + files
  end

  ActiveSupport.run_load_hooks(:library_folder_tree_builder, self)
end
