# frozen_string_literal: true

# One list on a page that holds several: the subhead with its count, the
# section's links at its far end (Add before View all, a bar between them),
# then the rows, or one quiet sentence when there are none. The library's
# root page and a host's settings pages draw every section with it, so a
# person moving between them reads one design.
#
#   render Ui::SectionComponent.new(title: "Notes", count: 3, empty: "No notes yet.",
#     actions: [link_to("Add note", …), link_to("View all", …)]) do
#     …rows…
#   end
#
# `actions` is markup rather than paths, because one section's Add opens a
# dialog instead of following a link. `note` is drawn under the subhead
# whether or not there are rows: what a narrowed list is narrowed to has to
# show when nothing matched, too.
class Ui::SectionComponent < FactorinLibrary::Component
  renders_one :note

  def initialize(title:, count:, empty:, actions: [], id: nil, tag: :div, classes: "mb-8")
    @title = title
    @count = count
    @empty = empty
    @actions = Array(actions).compact_blank
    @id = id
    @tag = tag
    @classes = classes
  end

  attr_reader :title, :count, :empty, :actions, :classes, :id

  def tag_name = @tag
end
