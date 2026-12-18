# frozen_string_literal: true

require "cgi"

# Resolves Obsidian-style markdown links from a content item origin to either
# a content item or a skill folder. Paths are the library's single
# namespace — real Folder rows plus content item names:
#
#     <library root>/
#       notes/roadmap.md                     (content items, any kind, any folder)
#       skills/my-skill/SKILL.md             ("skills" is an ordinary folder;
#                                             "my-skill" is a kind-"skill" Folder)
#
# A host that resolves links into something kept beside the library
# subclasses this and answers #resolve_absolute_target first.
#
# A link is read as standard markdown reads it first, and as Obsidian
# writes one second, so a library is compatible with Obsidian without
# deferring to it where the two disagree:
#   - from the library root:    /notes/foo.md
#   - from the origin's folder: ./notes/foo.md, ../notes/foo.md, and
#                               notes/foo.md, which then falls back to the
#                               library root (Obsidian's "absolute path in
#                               vault", and its shortest path when a name is
#                               not unique)
#   - a name:                   foo.md or foo, in the origin's folder, then
#                               anywhere in the library where it is unique
#                               (Obsidian's shortest path, and wikilinks)
# The two agree for an origin at the root; for one in a folder, a path that
# reaches a file from there wins over the same path from the root.
#
# .resolution says which way a link was read (#route): :path, the standard
# reading; :root, the root fallback; :name, the unique-name fallback.
#
# Returns one of:
#   {kind: "prompt"|"note", content_item: ContentItem, file_path: nil}
#   {kind: "skill",      skill: Skill, folder: Folder, content_item: nil, file_path: nil}
#   {kind: "skill_file", skill: Skill, folder: Folder, content_item: ContentItem,
#    file_path: "references/x.md"}   (path relative to the skill folder)
#   nil — link target does not match any known library node
class ContentLinkResolver
  # Convenience entry points.
  #
  # Origin-anchored resolution: relative and leaf-only links resolve against
  # the origin's enclosing folder; root-relative links resolve against the
  # origin's library root. The caller (the lookup endpoint) supplies the
  # origin only when the link genuinely lives inside a content item; ephemeral
  # text passes no origin and resolves via lookup_from_library instead.
  def self.lookup(origin:, link_target_path:)
    new(origin: origin, link_target_path: link_target_path).resolve
  end

  Resolution = Data.define(:result, :route)

  # As .lookup, with the way the link was read: a Resolution, or nil.
  def self.resolution(origin:, link_target_path:)
    resolver = new(origin: origin, link_target_path: link_target_path)
    result = resolver.resolve
    result && Resolution.new(result, resolver.route)
  end

  def self.lookup_from_library(library:, link_target_path:)
    new(origin: nil, link_target_path: link_target_path, explicit_library: library).resolve
  end

  # The item's path relative to its library root — which is also the root
  # Obsidian mounts as a vault, its own word for a library. A host reports
  # paths with it that a client can map to files; lookup_from_library accepts
  # the value back.
  def self.library_relative_path(content_item)
    content_item&.path
  end

  # Absolute URL for a content item's or a folder's page — the linkable twin
  # of .library_relative_path, for clients that want to hand a person a link
  # rather than open a local file. The page URL *is* the library path, so
  # everything with a path has one, on the host the engine is told to print
  # (FactorinLibrary.config.app_host). Nil where there is no host.
  def self.app_url(node)
    host = FactorinLibrary.config.app_host
    path = node && LibraryPathBuilder.page_path(node, library: node.library)
    return nil unless path && host.present?

    "https://#{host}#{path}"
  end

  # Strict resolution of a library-root-relative path — the rule the library URL
  # (/:library_slug/*path) follows. Same left-to-right walk as #resolve_path,
  # and deliberately without .lookup_from_library's library-wide unique-name
  # fallback: a page addresses one place, and a name that happens to be unique
  # somewhere else in the library is not that place.
  def self.lookup_path(library:, path:)
    new(origin: nil, link_target_path: path, explicit_library: library).resolve_absolute
  end

  attr_reader :origin, :link_target_path, :route

  def initialize(origin:, link_target_path:, explicit_library: nil)
    @origin = origin
    @link_target_path = link_target_path.to_s
    @explicit_library = explicit_library
  end

  def resolve
    return nil if link_target_path.strip.empty?
    return nil if external_url?(link_target_path)

    library = scoped_library
    return nil unless library

    raw = CGI.unescape(link_target_path.strip)

    # Bare leaf name (wikilink-style, single segment): origin folder first,
    # then a unique-name search across the whole library.
    unless raw.include?("/")
      return resolve_leaf(library, raw)
    end

    absolute = absolute_target_path(raw)
    found = routed(:path, absolute.present? && resolve_absolute_target(library, absolute))
    return found if found || !from_folder?(raw)

    rooted = normalize_path(raw)
    routed(:root, rooted.present? && resolve_absolute_target(library, rooted))
  end

  # See .lookup_path. Takes the path as given (a leading slash is optional,
  # since a URL glob never carries one) and refuses anything that climbs out of
  # the library root.
  def resolve_absolute
    return nil if link_target_path.strip.empty?

    library = scoped_library
    return nil unless library

    absolute = normalize_path(CGI.unescape(link_target_path.strip).delete_prefix("/"))
    return nil if absolute.nil? || absolute.empty?

    resolve_path(library, absolute, folders: true)
  end

  private

  # A multi-segment link, made library-root-relative: what it names. A
  # subclass resolving links into something kept beside the library answers
  # its own first and hands the rest here.
  def resolve_absolute_target(library, absolute)
    resolve_path(library, absolute)
  end

  def scoped_library
    @explicit_library || origin&.library
  end

  def external_url?(link)
    stripped = link.strip
    %w[http:// https:// mailto: // # ftp: data:].any? { |p| stripped.downcase.start_with?(p) }
  end

  # Combine link_target_path with the origin's folder into a library-root-relative
  # path (no leading slash).
  def absolute_target_path(raw)
    if raw.start_with?("/")
      # Leading slash means "from the library root".
      normalize_path(raw.delete_prefix("/"))
    elsif raw.start_with?("../", "./")
      # Explicitly relative: resolve against the origin's enclosing folder
      # (library root when there is no origin).
      origin_dir = origin&.folder&.path.to_s
      normalize_path(origin_dir.empty? ? raw : "#{origin_dir}/#{raw}")
    elsif from_folder?(raw)
      # Multi-segment without a prefix → from the origin's folder, as
      # markdown reads it (#resolve falls back to the library root).
      normalize_path("#{origin.folder.path}/#{raw}")
    else
      # From the root, where the origin's folder is the root.
      normalize_path(raw)
    end
  end

  # A path with no prefix, in an origin below the root, where the standard
  # reading and Obsidian's differ.
  def from_folder?(raw)
    !raw.start_with?("/", "./", "../") && origin&.folder.present?
  end

  # `result`, noting the way it was read; nil when there is none.
  def routed(route, result)
    return nil unless result

    @route = route
    result
  end

  # POSIX-style normpath: collapse "./" and "../" segments without touching the
  # filesystem. Returns nil if the path escapes the library root.
  def normalize_path(path)
    out = []
    path.split("/").each do |seg|
      next if seg.empty? || seg == "."
      if seg == ".."
        return nil if out.empty?
        out.pop
      else
        out << seg
      end
    end
    out.join("/")
  end

  # Resolve a library-root-relative path: a content item wins, then a skill
  # folder, then a path *into* a skill folder (a skill file).
  # folders: whether a plain folder is an answer.
  #
  # It is when a URL is being resolved — every folder has a page, and the
  # library path is that page's address. It is not when a wikilink is: a link
  # names a file, and `[[tasks]]` meaning the folder rather than a note
  # inside it would silently change where existing links point.
  def resolve_path(library, path, folders: false)
    if (item = ContentItem.find_by_path(library, path))
      return result_for_item(item)
    end

    if (folder = find_folder(library, path))
      return skill_result(folder) if folder.skill?
      # A folder inside a skill has no page: it is structure within the skill,
      # and the skill decides the license for everything under it.
      return (folders && !folder.in_skill?) ? folder_result(folder) : nil
    end

    # "…/my-skill/SKILL.md" style targets resolve to the skill itself; other
    # paths whose ancestor chain crosses a skill folder are skill files, which
    # find_by_path already found above — so only the SKILL.md alias remains.
    if path.end_with?("/#{SkillMd::FILENAME}")
      skill_folder = find_folder(library, path.delete_suffix("/#{SkillMd::FILENAME}"))
      return skill_result(skill_folder) if skill_folder&.skill?
    end

    nil
  end

  def result_for_item(item)
    skill_folder = enclosing_skill_folder(item)
    if skill_folder
      if item.name == SkillMd::FILENAME && item.folder_id == skill_folder.id
        skill_result(skill_folder)
      else
        {
          kind: "skill_file",
          skill: Skill.facade_from(skill_folder),
          folder: skill_folder,
          content_item: item,
          file_path: item.path.delete_prefix("#{skill_folder.path}/")
        }
      end
    else
      {kind: item.kind, content_item: item, file_path: nil}
    end
  end

  def folder_result(folder)
    {kind: "folder", folder: folder, content_item: nil, file_path: nil}
  end

  def skill_result(folder)
    {kind: "skill", skill: Skill.facade_from(folder), folder: folder, content_item: nil, file_path: nil}
  end

  def enclosing_skill_folder(item)
    item.folder&.self_and_ancestors&.find(&:skill?)
  end

  def find_folder(library, path)
    Folder.active.where(library_id: library.id).find_by("lower(path) = ?", path.downcase)
  end

  # Wikilink-style bare names: try the origin's own folder, then a unique
  # match anywhere in the library (items and skill folders). Obsidian omits the
  # ".md" extension in wikilinks, so retry with it appended.
  def resolve_leaf(library, leaf)
    candidates = [leaf]
    candidates << "#{leaf}.md" unless leaf.include?(".")

    if origin
      origin_dir = origin.folder&.path
      candidates.each do |name|
        path = [origin_dir, name].compact.join("/")
        result = routed(:path, resolve_path(library, path))
        return result if result
      end
    end

    candidates.each do |name|
      items = ContentItem.active.where(library_id: library.id)
        .where("lower(name) = ?", name.downcase).limit(2).to_a
      skill_folders = Folder.active.skills.where(library_id: library.id)
        .where("lower(name) = ?", name.downcase).limit(2).to_a

      next unless items.size + skill_folders.size == 1

      return routed(:name, items.first ? result_for_item(items.first) : skill_result(skill_folders.first))
    end

    nil
  end
end
