# frozen_string_literal: true

# A history a page at a time, newest first: PER_PAGE versions, then a frame
# that loads the next page when it is scrolled to, addressed by a cursor on
# version_number (`before`: the next page starts below it). A history is never
# loaded whole, however long it grows.
#
# A component including this answers #history_scope (every version it shows,
# in no particular order), #history_path(before:) (where a page is served)
# and #frame_owner (the record whose history this is, for the frame ids), and
# may answer #folded_with? to keep consecutive versions together: a page never
# ends inside such a run, so a fold is always drawn whole.
module Versions::Paging
  PER_PAGE = 50

  # nil for the newest page.
  attr_reader :before

  def versions = page.first

  # Whether there are versions older than this page.
  def older? = page.last

  # The cursor the next page starts from.
  def older_before = versions.last&.version_number

  # This page after the first: drawn into the frame the page before it left.
  def continuation? = before.present?

  def frame_id = before ? "#{base_frame_id}_before_#{before}" : base_frame_id

  def older_frame_id = "#{base_frame_id}_before_#{older_before}"

  def base_frame_id = dom_id(frame_owner, :versions)

  def folded_with?(_newer, _older) = false

  # Where the next page loads, once it is scrolled to: a frame the page
  # replaces with its own rows and its own frame for the page after. Its
  # rows' links and forms leave the frame for the whole page.
  def older_frame
    path = history_path(before: older_before)
    turbo_frame_tag(older_frame_id, src: path, loading: :lazy, target: "_top") do
      tag.div(class: "border-t border-border bg-background px-4 py-3 text-body-sm sm:px-6") do
        link_to(I18n.t("factorin_library.versions.older"), path, class: "action-link", data: {turbo_frame: older_frame_id})
      end
    end
  end

  # What the history tab draws until it is first shown: the frame the newest
  # page fills, loaded then. A page renders this in place of the history.
  def lazy? = @lazy

  def lazy_frame
    turbo_frame_tag(base_frame_id, src: history_path, loading: :lazy, target: "_top") do
      render(Ui::PageLoadingComponent.new)
    end
  end

  private

  def page
    @page ||= begin
      kept = window(before, PER_PAGE + 1)
      rest = kept.slice!(PER_PAGE..) || []
      # A run of versions that fold together is never split: the page takes
      # the rest of it, a window at a time.
      while rest.any? && folded_with?(kept.last, rest.first)
        kept << rest.shift
        rest = window(kept.last.version_number, PER_PAGE + 1) if rest.empty?
      end
      [kept, rest.any?]
    end
  end

  def window(before, size)
    scope = history_scope.reorder(version_number: :desc).limit(size)
    scope = scope.where(version_number: ...before) if before
    scope.to_a
  end
end
