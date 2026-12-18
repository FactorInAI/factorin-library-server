# Copies a note, prompt, attachment or skill from one library into another.
#
# Internal only: nobody reaches this from a page. A host uses it to place
# content it keeps elsewhere into a library, as when it seeds a new one. The
# copy records which item it came from (the origin_* columns on its first
# version, which every later version carries forward) and is otherwise an
# ordinary content item. A host that brings a copy up to date with its origin
# writes the origin's payload through #payload_for.
#
# A copy is the file, requirement declaration included, and the indexer
# derives the copy's requirement rows from it (RequirementsProjector): no row is
# copied. Each skill path a prompt's declaration carries is made to resolve at
# the destination — to the skill itself when the destination already has it,
# to an existing copy of it (found through origin ids), or to a fresh copy —
# and rewritten relative to where the copy sits. A path that
# named nothing at the origin is kept as written. Integration references copy
# unchanged.
#
# What a host keeps on an item or a folder beyond the core's columns is the
# host's to carry: it prepends #copy_host_additions through the
# :content_item_copier load hook. The core carries nothing more.
class ContentItemCopier
  # origin: a Prompt/Note facade (content item) or Skill facade (folder)
  # destination_library: the Library the copy lands in
  # user: the User recorded as author of the new ContentVersions
  # destination_folder: optional Folder the copy lands in (nil = library root)
  # Returns: the new facade
  def self.call(origin:, destination_library:, user:, destination_folder: nil)
    new(
      origin: origin,
      destination_library: destination_library,
      user: user,
      destination_folder: destination_folder
    ).call
  end

  def initialize(origin:, destination_library:, user:, destination_folder: nil)
    @origin = origin
    @destination_library = destination_library
    @user = user
    @destination_folder = destination_folder
  end

  def call
    RoleGuard.authorize!(@destination_library, :create, actor: @user, record: @destination_folder)
    ContentItem.transaction do
      if @origin.is_a?(Skill)
        Skill.facade_from(copy_skill_folder(@origin.folder, parent: @destination_folder))
      else
        copy_content_item(@origin.content_item, folder: @destination_folder).to_facade
      end
    end
  end

  # ── Shared with a sync of a copy ──────────────────────────────────────────
  #
  # A sync writes the origin's current payload onto an existing copy, and has
  # the same two hazards a copy does: a stored attachment's bytes, and a
  # declaration's skill paths, must both end up resolving at the destination.

  # The origin version's payload as `copy_item` may store it at
  # `version_number` (see #copied_payload).
  def payload_for(origin_item, origin_version, copy_item, version_number:)
    copied_payload(origin_item, origin_version, copy_item, version_number: version_number)
  end

  private

  # Resolves the destination-side counterpart of a required skill folder:
  #   1. skills the destination already owns — reference as-is
  #   2. an existing copy of this skill in the destination (matched via the
  #      origin reference its SKILL.md versions carry) — reuse rather than
  #      duplicate
  #   3. otherwise copy the skill too. A skill path cannot cross libraries, so
  #      this holds for every skill, whoever owns it. Required skills are
  #      dependencies rather than the thing being placed, so they land at
  #      the destination root.
  def destination_skill_for(skill_folder)
    return skill_folder if skill_folder.library_id == @destination_library.id

    existing_copy = existing_skill_copy(skill_folder)
    return existing_copy if existing_copy

    copy_skill_folder(skill_folder)
  end

  # Copies a single ContentItem (plus its metadata) into the destination
  # library and returns the new ContentItem. Memoized per origin id so any
  # future requirement cycle copies each item at most once and cannot recurse
  # forever.
  #
  # `folder` is the destination the copier chose (or, for skill subtree files,
  # the copied parent folder).
  def copy_content_item(origin_item, folder: nil)
    @item_copies_by_origin_id ||= {}
    return @item_copies_by_origin_id[origin_item.id] if @item_copies_by_origin_id.key?(origin_item.id)

    origin_version = origin_item.current_version
    raise "Origin has no versions" unless origin_version

    copy_item = ContentItem.create!(
      library: @destination_library,
      folder: folder,
      kind: origin_item.kind,
      name: available_item_name(origin_item.name, folder)
    )

    # Registered before the payload is copied, since rewriting its skill paths
    # can copy skills, so a cyclic requirement graph short-circuits instead of
    # recursing.
    @item_copies_by_origin_id[origin_item.id] = copy_item

    ContentVersion.create!(
      content_item: copy_item,
      version_number: 1,
      payload: copied_payload(origin_item, origin_version, copy_item),
      schema_version: origin_version.schema_version,
      source: "copy_sync",
      user: @user,
      origin_content_item_id: origin_item.id,
      origin_content_version_id: origin_version.id,
      origin_version_number: origin_version.version_number
    )

    copy_host_additions(from: origin_item, to: copy_item)

    copy_item.rebuild_index!

    copy_item
  end

  # A note or prompt copies as its payload, and so does a small text
  # attachment: its bytes are *in* the payload, so copying the row copies the
  # file and the copy owns it outright.
  #
  # A stored attachment's payload is a pointer, and a deep_dup there would
  # leave the copy reading the *origin library's* object — one library's file
  # silently backing another's, and a broken copy the moment the origin is
  # deleted. Those bytes are duplicated server-side into a key the destination
  # owns. The blank-key check below is what tells the two apart.
  def copied_payload(origin_item, origin_version, copy_item, version_number: 1)
    payload = origin_version.payload.deep_dup
    return rewrite_declaration(payload, origin_item, copy_item) unless origin_item.kind == "attachment"

    src_key = payload.dig("file", "key")
    return payload if src_key.blank?

    dest_key = AttachmentManager.storage_key_for(
      library_id: copy_item.library_id, content_item_id: copy_item.id,
      version_number: version_number, name: copy_item.name
    )
    FactorinLibrary.storage.copy(src_key: src_key, dest_key: dest_key)
    payload["file"] = AttachmentPointer.repoint(payload["file"], key: dest_key)
    payload
  end

  # Copies a skill folder and its whole subtree (SKILL.md + support files)
  # into the destination library. Memoized per origin folder id so a prompt
  # requiring the same skill through multiple paths copies it at most once.
  def copy_skill_folder(origin_folder, parent: nil)
    @skill_copies_by_origin_id ||= {}
    return @skill_copies_by_origin_id[origin_folder.id] if @skill_copies_by_origin_id.key?(origin_folder.id)

    copy_folder = Folder.create!(
      library: @destination_library,
      parent: parent,
      kind: "skill",
      name: available_folder_name(origin_folder.name, parent)
    )
    @skill_copies_by_origin_id[origin_folder.id] = copy_folder

    copy_subtree(origin_folder, copy_folder)
    # What a host keeps on a skill is on its folder, so the folder carries
    # it across, the same move the content-item path makes for its own.
    copy_host_additions(from: origin_folder, to: copy_folder)

    SkillIndexer.apply!(copy_folder)

    copy_folder
  end

  def copy_subtree(origin_folder, copy_folder)
    origin_folder.content_items.each do |item|
      copy_content_item(item, folder: copy_folder)
    end
    origin_folder.children.each do |child|
      copy_child = Folder.create!(
        library: @destination_library, parent: copy_folder, name: child.name, kind: child.kind
      )
      copy_subtree(child, copy_child)
    end
  end

  # What the host keeps on `from` (a ContentItem, or a skill's Folder) that
  # its copy `to` should carry too, before the copy is indexed. The core's
  # own columns are already across, so there is nothing to do here; a host
  # overrides it.
  def copy_host_additions(from:, to:) = nil

  # Only a prompt declares skill paths, relative to its own folder. A
  # declaration that is unreadable, or whose paths all stay as they are, is
  # kept byte for byte.
  def rewrite_declaration(payload, origin_item, copy_item)
    return payload unless origin_item.kind == Prompt.kind

    stored = payload["user_frontmatter"]
    if stored.is_a?(Hash) && stored.any?
      payload["user_frontmatter"] = rewritten_frontmatter(stored, origin_item, copy_item) || stored
    else
      parsed = ContentItem::Frontmatter.parse(payload["body"].to_s)
      frontmatter = rewritten_frontmatter(parsed[:user_frontmatter], origin_item, copy_item)
      payload["body"] = ContentItem::Frontmatter.render(user_frontmatter: frontmatter, body: parsed[:body]) if frontmatter
    end
    payload
  end

  # The frontmatter with each skill path pointing at the destination's
  # counterpart, or nil when nothing changes.
  def rewritten_frontmatter(frontmatter, origin_item, copy_item)
    declaration = RequirementsDeclaration.from_frontmatter(frontmatter, skill: false)
    return nil if declaration.unreadable? || declaration.skills.empty?

    origin_base = origin_item.folder&.path.to_s
    copy_base = copy_item.folder&.path.to_s
    paths = declaration.skill_paths.map do |relative|
      origin_skill = origin_skill_at(origin_item.library_id, origin_base, relative)
      next relative unless origin_skill

      SkillPath.relative(copy_base, destination_skill_for(origin_skill).path)
    end
    return nil if paths == declaration.skill_paths

    text = declaration.rewrite(skills: paths)
    RequirementsDeclaration.write_into(frontmatter, text)
  end

  def origin_skill_at(library_id, base, relative)
    Folder.active.skills.find_by(library_id: library_id, path: SkillPath.resolve(base, relative))
  rescue SkillPath::OutsideRoot, ArgumentError
    nil
  end

  # A skill copy is recognized by the origin reference its SKILL.md manifest
  # version carries (folders themselves have no version lineage).
  def existing_skill_copy(skill_folder)
    origin_manifest = skill_folder.content_items.active.find_by(name: SkillSchemaV1::REQUIRED_FILE)
    return nil unless origin_manifest

    Folder.active.skills
      .where(library_id: @destination_library.id)
      .joins(content_items: :content_versions)
      .where(content_items: {name: SkillSchemaV1::REQUIRED_FILE})
      .where(content_versions: {origin_content_item_id: origin_manifest.id})
      .first
  end

  # Collisions in the destination get a -2/-3 suffix, checked against both
  # sibling items and sibling folders (one namespace per parent).
  def available_item_name(base, folder)
    available_name(base, folder&.id)
  end

  def available_folder_name(base, parent)
    available_name(base, parent&.id)
  end

  def available_name(base, parent_id)
    candidate = base
    counter = 1
    while name_taken?(candidate, parent_id)
      counter += 1
      stem, dot, ext = base.rpartition(".")
      candidate = dot.empty? ? "#{base}-#{counter}" : "#{stem}-#{counter}.#{ext}"
    end
    candidate
  end

  def name_taken?(name, parent_id)
    ContentItem.active.where(library_id: @destination_library.id, folder_id: parent_id)
      .where("lower(name) = ?", name.downcase).exists? ||
      Folder.active.where(library_id: @destination_library.id, parent_id: parent_id)
        .where("lower(name) = ?", name.downcase).exists?
  end

  ActiveSupport.run_load_hooks(:content_item_copier, self)
end
