# frozen_string_literal: true

# A library's activity, a page at a time (LibraryActivity): the entries, then
# a frame that loads the page before them when it is scrolled to. Each entry
# is a component that draws its own row, so one a host adds is drawn here
# without the feed knowing what it is.
#
# On a page of the library (`embedded`) the newest is in a frame that knows its
# own address, which LibraryActivityBroadcaster asks to load again as the
# library changes. It is drawn already loaded (`complete`), so opening a page
# fetches nothing twice. What the frame is answered with carries no address:
# Turbo refuses a frame whose answer points back at the URL it came from.
class Activity::FeedComponent < FactorinLibrary::Component
  FRAME_ID = "library_activity"

  # page: the LibraryActivity::Page to draw. before: the time it was asked
  # for, nil for the newest. embedded: drawn within a page, rather than as the
  # answer to the frame's own request.
  def initialize(library:, page:, before: nil, embedded: false)
    @library = library
    @page = page
    @before = before
    @embedded = embedded
  end

  attr_reader :library, :before

  def entries = @page.entries

  def older? = @page.older_before.present?

  # A page after the first, drawn into the frame the page before it left.
  def continuation? = before.present?

  def frame_id(time = before) = time ? "#{FRAME_ID}_before_#{time.strftime("%s%6N")}" : FRAME_ID

  def frame_attributes
    return {target: "_top"} unless @embedded

    {src: path, target: "_top", complete: true}
  end

  def path(time = nil) = helpers.library_root_path(library.slug, {mode: :activity, before: time&.utc&.iso8601(6)}.compact)

  def older_frame
    older = @page.older_before
    turbo_frame_tag(frame_id(older), src: path(older), loading: :lazy, target: "_top") do
      tag.div(class: "border-t border-border px-4 py-3 text-body-sm") do
        link_to(t("factorin_library.activity.older"), path(older), class: "action-link", data: {turbo_frame: frame_id(older)})
      end
    end
  end
end
