# frozen_string_literal: true

# What an edit page does about a save over a version newer than the one it
# was opened on (VersionGuard), for every controller with such a page.
#
# The form posts the version it was opened on (`base_version`) and the
# service refuses the save when the file has moved on. Nothing is written:
# the edit page comes back with what the person typed and a notice saying who
# changed the file (ContentItems::StaleNoticeComponent), from which they see
# what changed or "Keep both", which saves what they typed as a new file
# beside the one that changed (#keeping_both?, #copy_name_for). No path here
# writes over the newer version, or over another file that has taken the
# address since the form was opened (#opened_on!).
#
# A controller rescues VersionGuard::Stale from its save and calls
# #render_stale_edit with a block that sets up what its edit view reads.
module StaleSaves
  extend ActiveSupport::Concern

  private

  # Whether this save is the notice's "Keep both".
  def keeping_both?(posted) = ActiveModel::Type::Boolean.new.cast(posted[:keep_both])

  # The name the person's copy takes beside `item`: the file's own, marked as
  # theirs, and free among its siblings.
  def copy_name_for(item)
    owner = current_user.name.to_s.strip
    ContentItem.sibling_name(
      library: item.library, folder_id: item.folder_id, name: item.name,
      label: owner.present? ? t("factorin_library.flash.stale_saves.copy_label", owner: owner) : t("factorin_library.flash.stale_saves.copy")
    )
  end

  # Holds a save to the file its form was opened on. A form is addressed by
  # the file's path, and a path can come to name another file: the one opened
  # is moved or archived, and a new one takes its name. The form posts the id
  # of the file it opened (`base_item_id`), and a save that now resolves to
  # another file is refused as a stale one is, with nothing written: a
  # version number alone would match the newcomer's.
  def opened_on!(item, posted)
    opened = posted[:base_item_id]
    return if opened.blank? || item.nil? || opened.to_s == item.id.to_s

    raise VersionGuard::Stale.new(item, item.current_version)
  end

  # The edit page again, as a refusal: the block assigns the form from what
  # was posted, and the view draws the notice from @stale.
  def render_stale_edit(error)
    @stale = error
    yield
    respond_to do |format|
      format.html { render :edit, status: :conflict }
      format.json { render json: {error: error.message}, status: :conflict }
    end
  end
end
