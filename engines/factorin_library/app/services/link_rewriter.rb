# frozen_string_literal: true

require "cgi"

# Keeps the links written in bodies true across a move or rename inside a
# library, and records the move or rename itself (LibraryEvent): every one a
# person or an agent makes passes through here, and a sync, which records its
# own, does not.
#
#   LinkRewriter.around(moved, user: current_user) { item.update!(folder: other) }
#
# `moved` is the ContentItem, or the Folder (a skill or an ordinary folder),
# being moved or renamed. Beside RequirementPathRewriter, and called where it
# is, inside the move's transaction.
#
# Before the block runs, the link table (ContentLink) says which files link
# to the moved file or to anything under the moved folder, by target id. Each
# of those files' current body is parsed again (ContentLinkParser; never the
# stored reference) and each link resolved, so it is known what every link
# names. The files being moved are read too, for their own relative links,
# which a move breaks from the other end.
#
# After it, each link is held to the way it was read (ContentLinkResolver's
# route), and one that no longer reaches what it named that way is rewritten
# (#holds?):
#
# - A markdown link read the standard way, from the root after a `/` and
#   from its file's folder otherwise, must still be: `[x](Plan.md)` beside
#   its file is a path with `./` left off, and a move that parts the two
#   rewrites it though the name would still find the file.
# - A markdown link only Obsidian's fallbacks read (a unique name, a path
#   from the root with no `/`) is left alone while one still reaches its
#   file, and once none does is rewritten as standard markdown reads it.
# - A wikilink is Obsidian's, not markdown's, and is left alone while any
#   route reaches its file: a bare name (`[[plan]]`) is rewritten on a rename.
#
# A rewritten link keeps its style: a relative one is recomputed from its
# file's folder, starting `./` or `../` where it did and with no prefix
# where it had none; a root path stays a root
# path; a `.md` left off stays off where it still reads; and an encoded one
# stays encoded. Each file is then written as a new version, by `user`, through the note or prompt manager, so
# the role, the version guard and the attribution are the ordinary write's.
# Each is read again under its own hold, so the body rewritten is the one
# there now, and written as a version of its own, never folded into the last
# one: a writer holding that version number is refused rather than writing
# over the repair.
#
# Moves and renames in one library take turns (.serialize!), from before
# either holds a row: a move holds what it moves and then each file it
# rewrites, so two crossing moves would otherwise each hold what the other
# waits for.
#
# The moved file's own links (a link to itself, a relative one) are rewritten
# into the save that moves it, when that save writes its body (`own: true`,
# #own_body), rather than in a second version the save would write over.
#
# A file under a mirror (unless the move is itself being written to that
# mirror, MirrorReadOnly.joinable?), or one the mover's role does not let
# them edit, is left as written, and its link shows broken; a skipped file
# never refuses the move. Every file read before is projected again after
# (LinkProjector), with every broken link in the library, which the move may
# have mended.
class LinkRewriter
  # The version message on each file rewritten, saying which it was (#message).
  # No path: the file rewritten may be read by someone who cannot read the
  # one that moved, and its new body already says all the link now names.
  MESSAGES = {
    move: "Updated links after a move",
    rename: "Updated links after a rename",
    both: "Updated links after a move and rename"
  }.freeze

  # The first key of the advisory lock .serialize! takes; the library is the
  # second.
  LOCK_KEY = 0x6c6e6b73

  def self.around(moved, user: nil, source: nil, attribution: nil, &)
    new(moved, user: user, source: source, attribution: attribution).around(&)
  end

  # Held until the surrounding transaction ends: every move or rename in the
  # library takes it before it holds any row, so two of them never wait on
  # each other's rows. Taken again inside the same transaction, it is already
  # held.
  def self.serialize!(library_id)
    ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql_array(
      ["SELECT pg_advisory_xact_lock(?, hashtext(?))", LOCK_KEY, library_id.to_s]
    ))
  end

  # What a link names, as a pair LinkProjector would store, and the way it
  # was read (ContentLinkResolver::Resolution#route).
  Target = Data.define(:type, :id, :manifest, :route)

  # What a name escapes in each style of link (#encode).
  WIKILINK_SYNTAX = /[#|\[\]%+]/
  MARKDOWN_SYNTAX = /[#()<>%+]/

  # `own`: the moved file is written by the caller after the block, so its
  # own links are left to #own_body rather than written here.
  def initialize(moved, user: nil, source: nil, attribution: nil, own: false)
    @moved = moved
    @user = user
    @source = source.presence || (user ? "editor" : "system")
    @attribution = attribution
    @own = own && moved.is_a?(ContentItem)
  end

  def around
    self.class.serialize!(library_id)
    item_ids, folder_ids = moved_targets
    @targets = {"ContentItem" => item_ids.to_set, "Folder" => folder_ids.to_set}
    names = [@moved.name]
    @from = @moved.path
    moving = moving_sources
    before = snapshot(linking_sources(item_ids, folder_ids) | moving, moving.map(&:id).to_set)
    @own_named = before.delete(@moved) if @own
    result = yield
    @to = current_path
    record_event!
    rewritten = rewrite!(before)
    stale = before.keys.map(&:id) - rewritten
    LinkProjector.reapply!(stale)
    own = @own ? [@moved.id] : []
    LinkProjector.reresolve!(library_id, item_ids: item_ids, folder_ids: folder_ids,
      namesakes: names | [@moved.name], except: rewritten + stale + own)
    result
  end

  # `body` (the moved file's current one when nil) with its own links made
  # true from where the file is now; `body` itself when none needed it.
  # Called after #around, with the body the caller's save writes.
  def own_body(body)
    return body unless @own_named

    text = body.nil? ? ContentItem.uncached { body_of(@moved) } : body.to_s
    rewrite_links(@moved, text, @own_named) || body
  end

  private

  def library_id = @moved.library_id

  # Where the moved file or folder is now, read past the record the block
  # may or may not have changed in place.
  def current_path = @moved.class.uncached { @moved.class.unscoped.find_by(id: @moved.id) }&.path || @moved.path

  # A rename changes the last segment, a move the rest; a save may do both.
  def message
    from, to = @from.to_s, @to.to_s
    renamed = File.basename(from) != File.basename(to)
    moved = File.dirname(from) != File.dirname(to)
    kind = if renamed && moved then :both
    elsif renamed then :rename
    else :move
    end
    MESSAGES.fetch(kind)
  end

  # The act, once the path has changed: a rename where the file or folder
  # stayed in its place, a move otherwise.
  def record_event!
    return if @from.to_s == @to.to_s

    action = (File.dirname(@from.to_s) == File.dirname(@to.to_s)) ? "renamed" : "moved"
    LibraryEvent.record!(action, @moved, user: @user, source: @source, attribution: @attribution, from: @from, to: @to)
  end

  # Everything a link could name that moves with `moved`: [item ids, folder ids].
  def moved_targets
    return [[@moved.id], []] if @moved.is_a?(ContentItem)

    folder_ids = subtree_folders.pluck(:id)
    [ContentItem.active.where(folder_id: folder_ids).pluck(:id), folder_ids]
  end

  def subtree_folders
    prefix = "#{Folder.sanitize_sql_like(@moved.path)}/%"
    Folder.active.where(library_id: library_id).where("path = ? OR path LIKE ?", @moved.path, prefix)
  end

  def linking_sources(item_ids, folder_ids)
    links = ContentLink.where(library_id: library_id)
    ids = links.where(target_item_id: item_ids).or(links.where(target_folder_id: folder_ids)).distinct.pluck(:source_id)
    ContentItem.active.where(id: ids, kind: LinkProjector::KINDS).to_a
  end

  # The notes and prompts that move, whose own relative links can break.
  def moving_sources
    if @moved.is_a?(ContentItem)
      return LinkProjector::KINDS.include?(@moved.kind) ? [@moved] : []
    end

    ContentItem.active.where(folder_id: subtree_folders.select(:id), kind: LinkProjector::KINDS).to_a
  end

  # {source => {#key => Target}}: for each file, what each link that matters
  # names now, and how. A link matters when it names something that moves,
  # or is written in a file that moves, whose folder it may be read from.
  def snapshot(sources, moving_ids)
    sources.uniq(&:id).to_h do |source|
      moving = moving_ids.include?(source.id)
      named = ContentLinkParser.links(body_of(source)).uniq { key(it) }.filter_map do |link|
        target = resolve(source, link.reference)
        next if target.nil? || !(moving || moves?(target))

        [key(link), target]
      end
      [source, named.to_h]
    end.reject { |_, named| named.empty? }
  end

  # The ids of the files rewritten.
  def rewrite!(before)
    before.filter_map { |source, named| ContentItem.uncached { rewrite_one!(source, named) } }
  end

  # Held first, and read past the query cache under the hold: the body
  # rewritten is the one there now, and nothing lands between the read and
  # the write. The version read is the write's base, and the write never
  # folds into it.
  def rewrite_one!(source, named)
    held = VersionGuard.held(ContentItem).find_by(id: source.id)
    return if held.nil? || held.is_archived? || !writable?(held)

    version = held.content_versions.order(version_number: :desc).pick(:version_number)
    text = rewrite_links(held, body_of(held), named)
    return unless text

    ContentKind[held.kind].manager_class.update!(item_id: held.id, body: text, base_version: version,
      coalesce: false, user: @user, source: @source, attribution: @attribution, message: message)
    held.id
  end

  # `body` with each link that no longer reaches what it named rewritten, or
  # nil when none needed it.
  def rewrite_links(source, body, named)
    replacements = ContentLinkParser.links(body).each_with_object({}) do |link, out|
      target = named[key(link)] or next
      rewritten = rewritten_reference(source, link, target)
      out[link] = rewritten if rewritten
    end
    replacements.empty? ? nil : ContentLinkParser.rewrite(body, replacements)
  end

  # Nor one under a mirror whose changes go to its repository, unless the
  # move itself is being written there (as RequirementPathRewriter), nor one
  # the mover may not edit.
  def writable?(source)
    return false if source.read_only? || !MirrorReadOnly.joinable?(source)

    RoleGuard.permits?(source.library, :edit, actor: @user, record: source)
  end

  def moves?(target) = @targets.fetch(target.type).include?(target.id)

  def relative?(reference) = reference.start_with?("./", "../")

  # A wikilink and a markdown link may share a reference, and read it apart.
  def key(link) = [link.reference, link.wikilink?]

  def body_of(source) = source.to_facade.payload["body"].to_s

  def resolve(source, reference)
    found = ContentLinkResolver.resolution(origin: source, link_target_path: reference)
    return unless found

    result = found.result
    case result[:kind]
    when "skill" then Target.new("Folder", result[:folder].id, manifest?(reference), found.route)
    when "folder" then nil
    else result[:content_item] && Target.new("ContentItem", result[:content_item].id, false, found.route)
    end
  end

  def manifest?(reference) = CGI.unescape(reference).downcase.end_with?("/#{SkillMd::FILENAME.downcase}")

  # The reference `link` should be to reach `target` from `source` now, or
  # nil where it still does, or where nothing written in its style would.
  def rewritten_reference(source, link, target)
    record = record_of(target)
    return unless record
    return if holds?(link, resolve(source, link.reference), target)

    candidates(source, link, record, target).find do |reference|
      reference != link.reference && parses?(link, reference) && writes?(link, resolve(source, reference), target)
    end
  end

  # Whether `link`, read now as `found`, still reaches `target` the way it
  # did: a markdown link read the standard way, read that way still; any
  # other, by any route.
  def holds?(link, found, target)
    same?(found, target) && (link.wikilink? || target.route != :path || found.route == :path)
  end

  # Whether a rewritten `link`, read as `found`, reaches `target` as it
  # should: a markdown link only ever the standard way.
  def writes?(link, found, target)
    same?(found, target) && (link.wikilink? || found.route == :path)
  end

  # Whether `reference`, written where `link` is, reads back as itself.
  def parses?(link, reference)
    written = if link.wikilink?
      "[[#{reference}]]"
    else
      reference.include?(" ") ? "[x](<#{reference}>)" : "[x](#{reference})"
    end
    ContentLinkParser.links(written).map(&:reference) == [reference]
  end

  def same?(found, target) = found && found.type == target.type && found.id == target.id

  def record_of(target)
    (target.type == "Folder") ? Folder.active.find_by(id: target.id) : ContentItem.active.find_by(id: target.id)
  end

  # What a link in this style may become, best first; #writes? picks.
  def candidates(source, link, record, target)
    written = CGI.unescape(link.reference)
    if link.wikilink? && link.bare?
      name = record.name
      name = name.delete_suffix(File.extname(name)) if File.extname(written).empty? && record.is_a?(ContentItem)
      # On a rename, a name the new one shares with another file is no
      # longer enough, and the path, with its extension, is.
      return [encode(link, name)] if name.casecmp?(written)

      return [encode(link, name), encode(link, "/#{record.path}")]
    end

    path = record.path
    path = "#{path}/#{SkillMd::FILENAME}" if target.manifest
    path = path.delete_suffix(File.extname(path)) if File.extname(written).empty? && record.is_a?(ContentItem)
    rooted = encode(link, "/#{path}")
    if written.start_with?("/")
      [rooted]
    elsif link.wikilink?
      relative?(written) ? [encode(link, relative(source.folder&.path, path)), rooted] : [encode(link, path), rooted]
    elsif target.route == :root
      # Obsidian's path from the root, no longer reaching: standard markdown
      # says the root with a `/`.
      [rooted]
    else
      # From the file's folder, explicitly (`./`) where it was written
      # explicitly (`./` or `../`). A path
      # without its `.md` reads only as a name, so one that leaves it off
      # gains it where a folder goes in.
      [path, record.path].uniq.flat_map do |to|
        from = encode(link, relative(source.folder&.path, to))
        bare = from.delete_prefix("./")
        relative?(written) ? [from, bare] : [bare, from]
      end.push(rooted).uniq
    end
  end

  # From the folder at `base` to `path`, always starting `./` or `../`.
  def relative(base, path)
    from = base.to_s.split("/")
    to = path.split("/")
    common = 0
    common += 1 while common < from.size && common < to.size - 1 && from[common] == to[common]
    up = from.size - common
    steps = (up.zero? ? ["."] : [".."] * up) + to.drop(common)
    steps.join("/")
  end

  # Encoded as the link was: a reference with a %-escape in it is encoded, and
  # so is a markdown one with no space in it, where a space would end the link.
  # Either way a character the link's own syntax reads (a `#` starting a
  # heading, a `|` an alias, a bracket or parenthesis ending it, a `%` an
  # escape, a `+` that ContentLinkResolver unescapes to a space) is escaped
  # in a name.
  def encode(link, path)
    encoded = link.reference.include?("%") || (!link.wikilink? && !link.reference.include?(" ") && path.match?(/\s/))
    return path.gsub(link.wikilink? ? WIKILINK_SYNTAX : MARKDOWN_SYNTAX) { format("%%%02X", it.ord) } unless encoded

    path.split("/", -1).map { |segment| segment.in?([".", ".."]) ? segment : CGI.escapeURIComponent(segment) }.join("/")
  end
end
