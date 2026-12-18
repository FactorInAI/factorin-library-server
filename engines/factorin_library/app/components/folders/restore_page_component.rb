# frozen_string_literal: true

# Putting a folder back the way it was at a point in time: the time is
# chosen, the page says what a restore to it would do (FolderRestorer::Plan),
# and a person confirms. Nothing changes until they do.
#
# The plan is the service's own account, drawn as three lists: the files
# whose content goes back, what comes back from the archive, and what is
# archived for having been created since. The page says what a restore does
# not undo, a move or a rename, before anyone confirms one.
class Folders::RestorePageComponent < FactorinLibrary::Component
  # The most rows one list draws; the count above it is always the whole.
  LIST_LIMIT = 100

  # at: the chosen time, nil until one is. plan: what a restore to it would
  # do, nil until a time is chosen or when it was refused. error: why it was
  # refused, in the service's words.
  def initialize(folder:, library:, at: nil, plan: nil, error: nil)
    @folder = folder
    @library = library
    @at = at
    @plan = plan
    @error = error
  end

  attr_reader :folder, :library, :at, :plan, :error

  def folder_path = LibraryPathBuilder.page_path(folder.path, library: library.slug)

  def restore_path = helpers.library_restore_folder_path(library.slug, id: folder.id)

  # Every change the plan makes, as one diff, opened in the resource viewer.
  def diff_path = helpers.library_restore_folder_diff_path(library.slug, id: folder.id, at: at.iso8601)

  # The field's value and its ceiling, in the zone the page names.
  def field_value = at&.in_time_zone&.strftime(FIELD_FORMAT)

  def field_max = Time.zone.now.strftime(FIELD_FORMAT)

  FIELD_FORMAT = "%Y-%m-%dT%H:%M"

  def zone_name = Time.zone.now.strftime("%Z")

  def chosen_time = at.in_time_zone.strftime("%-d %B %Y, %H:%M %Z")

  # A file's path as the plan leaves it: where it is, under the name it
  # comes back with.
  def path_of(record, name = nil)
    parent = record.is_a?(Folder) ? record.parent : record.folder
    [parent&.path, name || record.name].compact.join("/")
  end

  def returning = plan.returning_folders + plan.returning_items

  def archived = plan.archived_folders + plan.archived_items

  def shown(rows) = rows.first(LIST_LIMIT)

  def more(rows) = [rows.size - LIST_LIMIT, 0].max
end
