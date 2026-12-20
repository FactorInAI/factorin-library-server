# frozen_string_literal: true

# Puts a folder back the way it was at a point in time.
#
# Every version of every file is kept, so a folder as it was is a query, not
# a copy somebody had to take: for each file under the folder, the latest
# version written at or before the chosen time. Restoring writes that version
# back as a new one wherever it differs from the current one
# (ContentItemRestorer), brings back what was archived since, and archives
# what was created since. Nothing is destroyed either way, so a restore is
# undone by another: to a moment before it, or file by file from each one's
# history.
#
# .plan says what a restore would do and changes nothing, which is what a
# person confirms; .call builds the plan again and carries it out, in one
# transaction for the folder, so it lands whole or not at all. A confirmation
# names the plan it was given (Plan#fingerprint, `confirming:`): when the
# folder has changed since, so that a restore would now do something else,
# nothing is done and the person is shown the plan as it now is (Changed).
#
# The plan is carried out optimistically: nothing is held while it is built.
# Each row it changes is written by the write any other change to it would
# be, which holds that one row and is told the version the plan read
# (VersionGuard), and is first found where the plan found it. A row that
# has moved, been archived or brought back, or been written to since the
# plan is the same refusal, and takes the whole restore with it.
#
# What that leaves open is what the plan does not change. A file that
# already matched the time and is written to while the restore runs keeps
# that write, and a file created in the folder or moved into it after the
# plan was built stays: the folder is then not quite as it was, nothing is
# lost, and another restore puts it right.
#
# What it does not undo is a move or a rename: where a file sits is not
# versioned. A file is restored where it is now, under the name it has now,
# and one moved out of the folder since is not looked for. A file brought
# back where its name has since been taken comes back beside the one that
# took it (ContentItem.sibling_name).
#
# When a row was archived is its `archived_at`. One archived before that was
# recorded has none, and is left archived: it cannot be told from one that
# was already gone. Coming back clears the moment, so a file that was in the
# archive at the chosen time and has been brought back since stays: nothing
# says it was gone then.
#
# A skill restores with its files: they are files like any other, and each
# skill that changed has its new state recorded as a whole-skill version
# (SkillVersioner). A mirror is the repository's: a folder in or at one is
# refused (MirrorReadOnly), unless the host writes the mirror's changes to
# its repository, where the restore is one change there; and a mirror below
# the folder is left as it is and named in the plan.
#
# The role asked is `restore`, of the folder: destructive, because what was
# created since is archived, so it is a Member's and not an Editor's. Each
# write beneath it asks its own service, as any write does.
class FolderRestorer
  # The surface each change a restore makes says it came through, as the
  # versions it writes do (ContentItemRestorer).
  SOURCE = "rollback"

  # Refused for a reason the person can act on: a time that is not in the
  # past, or one from before the folder existed.
  class Error < StandardError; end

  # Refused because the folder is not as the plan found it: what a restore
  # would do is no longer what was confirmed. Nothing was written.
  class Changed < Error
    def initialize(folder)
      super("#{folder.name} has changed since this preview. Nothing was restored. Check what a restore does now, then confirm.")
    end
  end

  # A file whose content goes back: from the version it is at to the one it
  # was at.
  Rewrite = Struct.new(:item, :from, :to)
  # A file or folder that comes back from the archive, under `name` (its own,
  # unless that has been taken since).
  Return = Struct.new(:record, :name)

  # What a restore does, or did.
  class Plan
    attr_reader :folder, :at, :rewrites, :returning_items, :returning_folders,
      :archived_items, :archived_folders, :emptied_folders, :skipped_mirrors, :versions

    def initialize(folder:, at:)
      @folder = folder
      @at = at
      @rewrites = []
      @returning_items = []
      @returning_folders = []
      @archived_items = []
      @archived_folders = []
      @skipped_mirrors = []
      # Every folder that goes, children before their parents:
      # archived_folders names only the top of each branch.
      @emptied_folders = []
      # The version number each file the plan changes was at when it was
      # read, by the file's id: what each write is held to.
      @versions = {}
    end

    # What the plan does, as one short string: the same for two plans exactly
    # when they make the same changes. A confirmation carries the one it was
    # shown.
    def fingerprint
      parts = [
        at.utc.iso8601,
        rewrites.map { [it.item.id, it.from.version_number, it.to.version_number] }.sort,
        (returning_folders + returning_items).map { [it.record.id, it.name] }.sort,
        (archived_folders + archived_items).map(&:id).sort,
        skipped_mirrors.map(&:id).sort
      ]
      Digest::SHA256.hexdigest(parts.to_json)
    end

    # Whether the folder is already as it was.
    def empty?
      [rewrites, returning_items, returning_folders, archived_items, archived_folders].all?(&:empty?)
    end

    # What the restore would change, as one unified diff over every file it
    # touches, ordered by path: a file going back diffs from the version it
    # is at to the one it was at, one coming back from the archive as an
    # added file (at the version it comes back at, where it comes back), and
    # one archived as a removed one. nil when nothing's text would change.
    #
    # The plan reads versions without their payloads, so the ones a diff
    # needs are read whole here, in one query.
    def patch
      returning = returning_items.map { it.record.id }.to_set
      rewritten = rewrites.map { it.item.id }.to_set
      added = returning_items.map(&:record).reject { rewritten.include?(it.id) }
      latest = latest_version_ids(added + archived_items)
      changes = rewrites.map { [it.item, (it.from.id unless returning.include?(it.item.id)), it.to.id] } +
        added.map { [it, nil, latest[it.id]] } + archived_items.map { [it, latest[it.id], nil] }
      ActiveRecord::Associations::Preloader.new(records: changes.map(&:first), associations: :folder).call
      whole = ContentVersion.includes(:content_item).where(id: changes.flat_map { it.drop(1) }.compact).index_by(&:id)
      paths = changes.to_h { [it.first.id, planned_path(it.first)] }

      changes.sort_by { paths[it.first.id] }.filter_map do |item, from, to|
        if to
          ContentVersionDiffBuilder.call(previous_version: whole[from], current_version: whole[to], path: paths[item.id])
        elsif from
          ContentVersionDiffBuilder.removal(whole[from], path: paths[item.id])
        end
      end.presence&.join("\n")
    end

    private

    # Where a file stands once the restore is done: under the name it comes
    # back with (FolderRestorer#name_returns), in its folder's cached path
    # with every returning folder above it under the name it comes back with.
    def planned_path(item)
      back = returning_items.find { it.record.id == item.id }
      [renamed(item.folder&.path), back&.name || item.name].compact.join("/")
    end

    # A folder path with each returning folder in it renamed, the outermost
    # first, so a renamed folder inside a renamed one lands under both.
    def renamed(path, renames = folder_renames)
      return path if path.nil?

      from = renames.keys.select { path == it || path.start_with?("#{it}/") }.max_by(&:length)
      from ? renames[from] + path.delete_prefix(from) : path
    end

    # Each returning folder that comes back under another name: its path now
    # to its path then, built outermost first.
    def folder_renames
      @folder_renames ||= returning_folders.reject { it.name == it.record.name }
        .sort_by { it.record.path.count("/") }
        .each_with_object({}) do |back, renames|
          parent = File.dirname(back.record.path)
          renames[back.record.path] = [(renamed(parent, renames) unless parent == "."), back.name].compact.join("/")
        end
    end

    # Each file's current version id, by the file's id.
    def latest_version_ids(items)
      ContentVersion.where(content_item_id: items.map(&:id)).order(:content_item_id, version_number: :desc)
        .select("DISTINCT ON (content_item_id) id, content_item_id").to_h { [it.content_item_id, it.id] }
    end
  end

  def self.plan(folder:, at:, user:) = new(folder: folder, at: at, user: user).plan

  # confirming: the fingerprint of the plan the person was shown, when they
  # were shown one.
  def self.call(folder:, at:, user:, confirming: nil) = new(folder: folder, at: at, user: user).call(confirming: confirming)

  def initialize(folder:, at:, user:)
    @folder = folder
    @at = at
    @user = user
  end

  # What a restore to the time would do. Asks what .call asks, so a plan is
  # only ever shown to someone who may carry it out.
  def plan
    authorize!
    build_plan
  end

  def call(confirming: nil)
    authorize!
    # Under a mirror the host writes back, the whole restore is one change
    # to its repository (MirrorReadOnly.write).
    plan = MirrorReadOnly.write(into: @folder, user: @user, source: "rollback",
      message: "Restore #{@folder.name} to #{@at.utc.strftime("%-d %B %Y, %H:%M UTC")}") do
      Folder.transaction do
        built = build_plan
        raise Changed, @folder if confirming && confirming != built.fingerprint

        apply!(built)
        built
      end
    end
    LibraryChanges.tree_changed(library: @folder.library)
    plan
  rescue VersionGuard::Stale, ActiveRecord::Deadlocked
    # A file the plan changes was written to after the plan read it, or
    # another writer was changing the same rows at the same moment. The
    # transaction has gone, with everything the restore had done.
    raise Changed, @folder
  end

  private

  def authorize!
    RoleGuard.authorize!(@folder.library, :restore, actor: @user, record: @folder)
    MirrorReadOnly.assert_accepts!(@folder) unless @folder.mirror_written_back?
    raise Error, "#{@folder.name} is archived. Restore the folder that holds it." if @folder.is_archived?
    raise Error, "Choose a time in the past." if @at.nil? || @at > Time.current
    raise Error, "#{@folder.name} was created after that time." if @folder.created_at > @at
  end

  # ── The plan ────────────────────────────────────────────────────────────────

  def build_plan
    plan = Plan.new(folder: @folder, at: @at)
    folders = subtree(plan)
    # The folders that are there once the restore is done: the live ones, and
    # the archived ones that come back. A folder comes back only under one
    # that is there, so the walk is from the top.
    present = {@folder.id => true}
    folders.each do |folder|
      present[folder.id] = present[folder.parent_id] && (!folder.is_archived? || archived_since?(folder))
      plan.returning_folders << Return.new(folder, nil) if present[folder.id] && folder.is_archived?
    end

    items = ContentItem.where(folder_id: [@folder.id, *folders.map(&:id)]).includes(:folder).order(:created_at).to_a
    kept_in = Hash.new(0)
    targets = versions_at(items)
    current = current_versions(items)
    items.each do |item|
      next unless present[item.folder_id]

      plan.versions[item.id] = current[item.id]&.version_number
      if item.created_at > @at
        plan.archived_items << item unless item.is_archived?
        next
      end
      next if item.is_archived? && !archived_since?(item)

      plan.returning_items << Return.new(item, nil) if item.is_archived?
      kept_in[item.folder_id] += 1
      from, to = current[item.id], targets[item.id]
      plan.rewrites << Rewrite.new(item, from, to) if from && to && from.checksum != to.checksum
    end

    plan_emptied_folders(plan, folders, present, kept_in)
    name_returns(plan)
    plan
  end

  # Every folder under the one restored, archived ones included, parents
  # before children. A mirror and what is under it are the repository's, so
  # the walk stops there and the plan names it.
  def subtree(plan)
    children = Folder.where(library_id: @folder.library_id).where.not(id: @folder.id)
      .includes(:git_source).order(:created_at).group_by(&:parent_id)
    found = []
    queue = [@folder.id]
    until queue.empty?
      children.fetch(queue.shift, []).each do |child|
        if child.mirror?
          plan.skipped_mirrors << child unless child.is_archived?
          next
        end
        found << child
        queue << child.id
      end
    end
    found
  end

  def archived_since?(record) = record.archived_at.present? && record.archived_at > @at && record.created_at <= @at

  # A folder created since goes with what was created in it: it is archived
  # when nothing that stays is left in it, neither a file nor a folder.
  # Children are asked before their parents, and only the top of each
  # archived branch is named to the person. Every live file in a folder that
  # goes was created since, so it is one the plan archives by name already.
  # A mirror the walk left alone stays, so the folder holding it does too:
  # archiving that one would archive the mirror under it.
  def plan_emptied_folders(plan, folders, present, kept_in)
    holds = Hash.new(false)
    plan.skipped_mirrors.each { holds[it.parent_id] = true }
    gone = Set.new
    folders.reverse_each do |folder|
      next unless present[folder.id]

      if folder.created_at > @at && kept_in[folder.id].zero? && !holds[folder.id]
        gone << folder.id
        plan.emptied_folders << folder
      else
        holds[folder.parent_id] = true
      end
    end
    plan.archived_folders.concat(folders.select { gone.include?(it.id) && !gone.include?(it.parent_id) })
  end

  # The name each returning row comes back under: its own, or one beside
  # whatever has taken it since. Rows this restore archives have given their
  # names up; rows it brings back hold theirs.
  def name_returns(plan)
    leaving = (plan.archived_items + plan.archived_folders).map(&:id).to_set
    held = Hash.new { |names, parent_id| names[parent_id] = names_in(parent_id, leaving) }
    (plan.returning_folders + plan.returning_items).each do |back|
      record = back.record
      parent_id = record.is_a?(Folder) ? record.parent_id : record.folder_id
      back.name = record.name
      if held[parent_id].include?(record.name.downcase)
        back.name = free_name(record, held[parent_id])
      end
      held[parent_id] << back.name.downcase
    end
  end

  def names_in(parent_id, leaving)
    items = ContentItem.active.where(library_id: @folder.library_id, folder_id: parent_id).pluck(:id, :name)
    folders = Folder.active.where(library_id: @folder.library_id, parent_id: parent_id).pluck(:id, :name)
    (items + folders).to_h.except(*leaving).values.to_set(&:downcase)
  end

  # ContentItem.sibling_name, against the names held once the plan is done
  # rather than the ones held now. A skill keeps to a skill's name.
  def free_name(record, held)
    hyphenated = record.is_a?(Folder) && record.skill?
    (1..).each do |attempt|
      label = ["restored", (attempt if attempt > 1)].compact.join(hyphenated ? "-" : " ")
      extension = record.is_a?(ContentItem) ? record.name[ContentItem::HAS_EXTENSION].to_s : ""
      base = record.name.delete_suffix(extension)
      candidate = hyphenated ? "#{base}-#{label}" : "#{base} (#{label})#{extension}"
      return candidate unless held.include?(candidate.downcase)
    end
  end

  # ── Versions, without their payloads ────────────────────────────────────────

  VERSION_COLUMNS = "DISTINCT ON (content_item_id) id, content_item_id, version_number, checksum, created_at"

  # Each file's version at the time: the latest written at or before it. A
  # file that was there with none that early (its first version has been
  # folded into since, which restamps it) is as its first version has it.
  def versions_at(items)
    ids = items.select { it.created_at <= @at }.map(&:id)
    found = newest(ContentVersion.where(content_item_id: ids).where(created_at: ..@at))
    missing = ids - found.keys
    found.merge(
      ContentVersion.where(content_item_id: missing).select(VERSION_COLUMNS)
        .order(:content_item_id, :version_number).index_by(&:content_item_id)
    )
  end

  def current_versions(items) = newest(ContentVersion.where(content_item_id: items.map(&:id)))

  def newest(scope)
    scope.select(VERSION_COLUMNS).order(:content_item_id, version_number: :desc).index_by(&:content_item_id)
  end

  # ── Carrying it out ─────────────────────────────────────────────────────────

  # In an order that keeps every name free when it is needed: what was
  # created since leaves first, then folders come back from the top, then
  # files, then content goes back. Files are taken lowest id first within
  # each step, and each is held by its own write and by nothing before it.
  def apply!(plan)
    plan.archived_items.sort_by(&:id).each { archive_item!(it, plan) }
    plan.emptied_folders.each { archive_folder!(it) }

    plan.returning_folders.each { bring_back_folder!(it) }
    plan.returning_items.sort_by { it.record.id }.each { bring_back_item!(it, plan) }
    plan.rewrites.sort_by { it.item.id }.each do |rewrite|
      # As the row now is: a file that has just come back is read live, and
      # under the name it came back with.
      item = held!(rewrite.item, archived: false)
      ContentItemRestorer.call(
        content_item: item, target_version_number: rewrite.to.version_number,
        base_version: rewrite.from.version_number, user: @user, message: message, broadcast: false
      )
    end

    # What requires a skill that came back resolves to it again.
    RequirementsProjector.reresolve!(@folder.library_id) if plan.returning_folders.any? { it.record.skill? }
    record_skills!(plan)
  end

  # The row the plan read, held until the restore ends and found where the
  # plan found it: under the same folder, and archived or not as it was.
  # Anything else is a folder that has changed since the plan.
  def held!(record, archived:)
    held = VersionGuard.held(record.class).find(record.id)
    place = record.is_a?(Folder) ? :parent_id : :folder_id
    raise Changed, @folder unless held[place] == record[place] && held.is_archived? == archived

    held
  end

  # One file created since, by its id and at the version the plan read: the
  # archive any other surface asks for, so the role and the mirror are asked
  # there, of the held row.
  def archive_item!(item, plan)
    held!(item, archived: false)
    ContentItem.kind_class(item.kind, :manager_class)
      .archive!(item_id: item.id, user: @user, base_version: plan.versions[item.id], source: SOURCE, broadcast: false)
  end

  # One folder created since, and that row alone: what was in it has been
  # archived by name above, so nothing is archived for being under it.
  #
  # A file or folder that arrived in it after the plan was built makes it a
  # folder the plan did not describe, and is refused. One whose move commits
  # between that check and the end of the restore is not seen, and is left
  # live in an archived folder: it and its versions are kept, and a restore
  # of the enclosing folder to a time before this one brings the folder back
  # with it.
  def archive_folder!(folder)
    held = held!(folder, archived: false)
    RoleGuard.authorize!(held.library, :archive, actor: @user, record: held)
    MirrorReadOnly.assert_removable!(held)
    raise Changed, @folder if held.content_items.active.exists? || held.children.active.exists?

    held.update!(is_archived: true)
    LibraryEvent.record!("archived", held, user: @user, source: SOURCE)
  end

  def bring_back_folder!(back)
    folder = held!(back.record, archived: true)
    RoleGuard.authorize!(folder.library, :roll_back, actor: @user, record: folder)
    folder.update!(is_archived: false, name: back.name)
    LibraryEvent.record!("restored", folder, user: @user, source: SOURCE)
    SkillIndexer.apply!(folder) if folder.skill?
  end

  # Held, so the folder it sits in is read as it now is: back, and under the
  # name it came back with.
  def bring_back_item!(back, plan)
    item = held!(back.record, archived: true)
    VersionGuard.hold!(item, plan.versions[item.id])
    RoleGuard.authorize!(item.library, :roll_back, actor: @user, record: item)
    item.update!(is_archived: false, name: back.name)
    LibraryEvent.record!("restored", item, user: @user, source: SOURCE)
    item.rebuild_index!
  end

  # Every skill a change landed in, as it now stands: one whole-skill version
  # each, and its index row. Its SKILL.md names the folder it is in first: a
  # skill that came back under another name (its own was taken), or whose
  # manifest went back to a version from before a rename, which a restore
  # does not undo, would otherwise say one name and sit under another.
  def record_skills!(plan)
    touched = plan.rewrites.map(&:item) + plan.returning_items.map(&:record) + plan.archived_items
    folder_ids = touched.map(&:folder_id).uniq
    skills = Folder.where(id: folder_ids).filter_map(&:enclosing_skill).uniq
    skills += plan.returning_folders.map(&:record).select(&:skill?)
    skills.uniq.each do |skill|
      skill = Folder.find(skill.id)
      next if skill.is_archived?

      SkillManager.restate_name!(skill_id: skill.id, user: @user)
      SkillVersioner.record!(skill, source: "rollback", user: @user)
      SkillIndexer.apply!(skill)
    end
  end

  # What each rolled-back version says of itself in its file's history.
  def message = "Restored with #{@folder.name} to #{@at.utc.strftime("%-d %B %Y, %H:%M UTC")}"
end
