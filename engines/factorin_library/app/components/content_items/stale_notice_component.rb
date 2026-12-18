# frozen_string_literal: true

# What a save is answered with when the file changed while it was being
# edited (VersionGuard::Stale): who saved the newer version and through what,
# that nothing was saved, and the two ways on. "View changes" shows what
# changed between the version the form was opened on and the one there now,
# and "Keep both" saves what the person typed as a new file beside it. There
# is no way to save over the newer version from here.
#
# Drawn on the edit page a note, a prompt, a text attachment or a skill's
# file came from, above the fields the person filled, which the page keeps.
class ContentItems::StaleNoticeComponent < FactorinLibrary::Component
  # stale: the refusal. base_version: the version the form was opened on.
  # form_id and scope: the edit form, which "Keep both" submits.
  # opened_item_id: the file the form was opened on, when the form says.
  def initialize(stale:, base_version:, form_id:, scope:, opened_item_id: nil)
    @stale = stale
    @base_version = base_version
    @opened_item_id = opened_item_id
    @form_id = form_id
    @scope = scope
  end

  attr_reader :form_id

  def version = @stale.current_version

  def item = @stale.content_item

  # Whether the refusal is over another file altogether: the one the form
  # was opened on has been moved or archived, and this one has its address
  # (StaleSaves#opened_on!). There are no changes to show between the two.
  def replaced? = @opened_item_id.present? && @opened_item_id.to_s != item.id.to_s

  # "Ada saved version 7 through MCP."
  def what_happened
    return t("factorin_library.content_items.stale_notice.replaced") if replaced?

    through = version.source_label
    if (name = version.user&.then { helpers.person_name(it) })
      t("factorin_library.content_items.stale_notice.saved_by", name: name, version: version.version_number, source: through)
    else
      t("factorin_library.content_items.stale_notice.arrived", version: version.version_number, source: through)
    end
  end

  # Where the viewer fetches the changes since the version the form opened on.
  def changes_path
    helpers.library_diff_content_item_version_path(
      library_slug: item.library.slug, content_item_id: item.id,
      version_number: version.version_number, since: @base_version
    )
  end

  def keep_both_name = "#{@scope}[keep_both]"

  def container_classes
    "#{Ui::Pill::FILLS[:warning]} border #{Ui::Pill::HAIRLINES[:warning]} #{Ui::AlertComponent::NO_HALO}"
  end
end
