# frozen_string_literal: true

# A content item's history, newest first: one Versions::RowComponent per
# version, of a note, a prompt, an attachment or a skill's file.
#
# Consecutive versions a host knows to be one burst of work are folded under
# the newest of them, with the rest one click away: each folded version is
# still a full row with its own diff and rollback. A host says which belong
# together (#folded_with?) and what the fold is called (#fold_label), from a
# module prepended through the :versions_content_history_component load hook,
# reading #item and #versions. What the rows load with the versions is the
# model's (ContentVersion.history_preloads), the same for every history.
# With none, every version stands alone. The history is drawn a page at a
# time (Versions::Paging).
class Versions::ContentHistoryComponent < FactorinLibrary::Component
  include Versions::Paging

  # editable: whether the viewer may write the item, and so roll it back.
  # before: the page to draw, as Versions::Paging counts them; nil for the
  # newest. lazy: draw only the frame the newest page loads into, when shown.
  def initialize(content_item:, editable: false, before: nil, lazy: false)
    @content_item = content_item
    @editable = editable
    @before = before&.to_i
    @lazy = lazy
  end

  attr_reader :editable

  def item = @content_item

  def history_scope = item.versions.in_history.includes(*preloads)

  def history_path(before: nil) = LibraryPathBuilder.page_path(item, library: item.library, mode: "history", before: before)

  def frame_owner = item

  # What each row reads besides the version, loaded with it.
  def preloads = ContentVersion.history_preloads

  # Runs of consecutive versions that belong together, newest first. A page
  # never ends inside one (Versions::Paging).
  def groups
    @groups ||= versions.chunk_while { |newer, older| folded_with?(newer, older) }.to_a
  end

  # What a fold's summary says of the versions it holds after the first.
  def fold_label(group) = I18n.t("factorin_library.versions.content_history.fold", count: group.size - 1)

  ActiveSupport.run_load_hooks(:versions_content_history_component, self)
end
