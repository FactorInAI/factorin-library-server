# frozen_string_literal: true

# A version in the library's activity feed (LibraryActivity): the row its
# file's history draws, naming the file. Whatever a host says there about who
# wrote the version (`attribution`, #verb) it says here, from the one hook.
#
# version: read by LibraryActivity, without its payload and its diff, and
# with `has_diff` in their place.
class Activity::VersionRowComponent < Versions::RowComponent
  def initialize(version:)
    super(version: version, editable: false)
  end

  def at = version.created_at

  def headline
    t("factorin_library.activity.headline_html", verb: verb,
      subject: render(Activity::SubjectComponent.new(record: content_item)))
  end

  # A text file's diff is computed just after its version is written, so it
  # is offered before it is there. An archived file's is not: its page and
  # its history are closed.
  def changes? = !content_item.is_archived? && (version.has_diff || content_item.kind != "attachment")
end
