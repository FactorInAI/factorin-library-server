# frozen_string_literal: true

# The library's own records — an item, or a skill's folder — as rows of
# Ui::ResourceListComponent, on the library page and each kind's index. The
# row's shape is the list's; this fills it from the record: its last edit,
# whether a mirror keeps it read-only, and its badges.
#
#   rows = LibraryIndexRows.new(library: library)
#   render Ui::ResourceListComponent.new(items: notes.map { |note|
#     rows.row(note, title: note.name, path: note_path(note), emblem: icon_for(note))
#   })
#
# The core's rows carry no badges beyond Read-only, which the list draws from
# `read_only:`. A host that marks some of the library's records (a badge only
# it knows how to award) adds them by overriding #badges_for through the
# :library_index_rows load hook, run at the end of this class; see
# config/initializers/library_host.rb in a host.
class LibraryIndexRows
  def initialize(library:)
    @library = library
  end

  attr_reader :library

  # One row. `title`, `path` and `emblem` are the caller's, since how a record
  # is named and reached depends on the page; `description` is the caller's
  # too, cut to the length its page has room for.
  def row(record, title:, path:, emblem: nil, description: nil)
    {
      title: title,
      emblem: emblem,
      path: path,
      description: description,
      updated_at: record.updated_at,
      read_only: record.respond_to?(:read_only?) && record.read_only?,
      badges: badges_for(record)
    }
  end

  private

  # What the row says about the record besides its name and Read-only: a list
  # of renderables, drawn in order after the title.
  def badges_for(_record) = []

  ActiveSupport.run_load_hooks(:library_index_rows, self)
end
