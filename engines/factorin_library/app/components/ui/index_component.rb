# frozen_string_literal: true

# One index under a tab: a toolbar, then the rows. Every list of a page's
# things draws with this, and so does Ui::ResourceListComponent, so a person
# moving between them reads one design:
#
#   [ Find a note…               ]                           [ New note ]
#   row
#   row
#
# The search sits at the left of the toolbar and the page's one action — New,
# Add — at its right, on the same line, above the first row. Neither is drawn
# where there is nothing to do with it: no search over an empty list, no
# action for someone who may not take it.
#
# Search is client-side (resource_list_controller.js): each row carries its
# searchable text, and rows that do not match are hidden.
#
# The count is not drawn here. It is the tab's (Ui::TabsComponent), and the
# tab is what names the list.
#
#   render Ui::IndexComponent.new(search: "Find a note…", empty: "No notes yet.") do |index|
#     index.with_action { link_to "New note", path, class: "btn btn-primary" }
#     notes.each do |note|
#       index.with_row(filter_text: note.name) { render(Row.new(note)) }
#     end
#   end
class Ui::IndexComponent < FactorinLibrary::Component
  class Row < FactorinLibrary::Component
    def initialize(filter_text: nil)
      @filter_text = filter_text.to_s.downcase
    end

    def call
      tag.div(content, data: {resource_list_target: "row", filter_text: @filter_text})
    end
  end

  renders_one :action
  # What a narrowed list is narrowed to, under the toolbar and drawn whether
  # or not anything matched.
  renders_one :note
  renders_many :rows, Row

  # search — the search field's placeholder, or nil for no search
  # empty  — the one quiet sentence drawn when there are no rows
  # id     — the index's anchor, for a link to the list itself
  # class  — the index's own extra classes (the space before what follows it)
  def initialize(search: nil, empty: I18n.t("factorin_library.ui.nothing_here_yet"), id: nil, class: nil)
    @search = search
    @empty = empty
    @id = id
    @extra_class = binding.local_variable_get(:class)
  end

  attr_reader :search, :empty, :id, :extra_class

  def searchable? = search.present? && rows.any?

  # The filter field's id: it filters in place and submits nothing, and a
  # field with neither an id nor a name is one browsers report.
  def search_id = "#{id.presence || "index-#{object_id}"}-search"

  def toolbar? = searchable? || action?
end
