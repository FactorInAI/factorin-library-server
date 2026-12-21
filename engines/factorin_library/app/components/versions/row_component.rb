# frozen_string_literal: true

# One version in a content item's history (Versions::ContentHistoryComponent):
# its number, which rolls back to it where the viewer may write, what was done
# and through what, who did it, the message it was saved with, the diff, and
# when, and when its bytes were written where that was before they arrived
# (WrittenAt).
#
# A host says more about who wrote a version (`attribution`, drawn where the
# author's name goes) from a module prepended through the
# :versions_row_component load hook, reading #version.
class Versions::RowComponent < FactorinLibrary::Component
  renders_one :attribution

  # editable: whether the viewer may write the item, and so roll it back.
  def initialize(version:, editable: false)
    @version = version
    @editable = editable
  end

  attr_reader :version

  # What was done (Versions::Verbs); a host that knows more may say more.
  def verb = Versions::Verbs.for(version)

  # The row's title, ahead of the source badge.
  def headline = t("factorin_library.versions.verb_via", verb: verb)

  # The day the version says it was written, where it arrived later than
  # that (an import, an upload, a mirror's history); nil for a version
  # written here, whose time is the row's own.
  def written_on
    return nil if version.written_at.nil? || version.written_at.to_date == version.created_at.to_date

    I18n.l(version.written_at.to_date, format: t("factorin_library.versions.row.written_format"))
  end

  # Whether the row offers the version's diff.
  def changes? = version.diff.present?

  def rolled_back_from_version_number
    version.rollback_version_number if version.source == "rollback"
  end

  def content_item = version.content_item

  def current_version?
    content_item.current_version&.version_number == version.version_number
  end

  def rollbackable?
    @editable && !current_version? && content_item.rollbackable?
  end

  def rollback_path
    helpers.library_rollback_content_item_version_path(
      library_slug: content_item.library.slug,
      content_item_id: content_item.id,
      version_number: version.version_number
    )
  end

  # Where the resource viewer fetches this version's unified diff from.
  def diff_path = self.class.diff_path(version)

  def self.diff_path(version)
    item = version.content_item
    Rails.application.routes.url_helpers.library_diff_content_item_version_path(
      library_slug: item.library.slug,
      content_item_id: item.id,
      version_number: version.version_number
    )
  end

  ActiveSupport.run_load_hooks(:versions_row_component, self)
end
