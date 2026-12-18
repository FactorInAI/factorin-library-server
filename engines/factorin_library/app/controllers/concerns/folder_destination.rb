# frozen_string_literal: true

# Resolving "which folder should this go in" from a request.
#
# One rule everywhere: blank means the library root, and the lookup is scoped to
# the current library so a folder belonging to someone else is not found rather
# than written into.
#
# Where the id comes from differs by form — most kinds nest it under their own
# params key, the upload forms post it flat — so a controller overrides
# `default_destination_folder_id` and nothing else.
module FolderDestination
  extend ActiveSupport::Concern

  included do
    helper_method :library_role_writes?
  end

  private

  # A member whose library role writes files anywhere, the library root
  # included, and the service refuses what it must (a mirror, a closed library).
  # Anyone else has no library root to default to, and may file only where
  # ContentAccess says they may: inside a folder a grant lets them write in.
  # Anything else is not found, the same answer a foreign folder id gets.
  def destination_folder(folder_id = default_destination_folder_id)
    folder = folder_id.present? ? current_library.folders.active.find(folder_id) : nil
    return folder if library_role_writes?
    raise ActiveRecord::RecordNotFound, "Folder not found" unless folder && ContentAccess.for(current_user, folder).accepts_children?

    folder
  end

  # Whether the member's role in the library as a whole writes, rather than a
  # grant on one folder. The library root, and anything library-wide a write
  # brings with it (a mirror's credential), is this role's alone.
  def library_role_writes? = !!current_membership&.library_role&.permits?(:edit)

  # What the toast says when a move is refused. A destination that is missing,
  # foreign or outside what the person may write in is one answer, and never the finder's
  # own message, which names a table and an id. A model that refused says why in
  # its own words; a manager's domain error already reads as a sentence.
  def move_refusal_message(error)
    case error
    when ActiveRecord::RecordNotFound then t("factorin_library.flash.folder_destination.move_refused")
    when ActiveRecord::RecordInvalid then error.record.errors.full_messages.to_sentence
    else error.message
    end
  end

  # Flat by default: what the upload forms and the drag-and-drop payload send.
  def default_destination_folder_id
    params[:folder_id]
  end

  # Where the new-content interstitial says the thing will land. nil is the
  # library root, which the path bar writes as a bare "*".
  def destination_path(folder_id = params[:folder_id])
    destination_folder(folder_id)&.path
  end

  # The folders a person may file library content into, as [path, id] pairs for
  # a select (VisibleLibrary#writable_folders). Skill folders are absent: a
  # skill's files are the skill's, and are made from its own page. The library
  # root is offered to a library role that writes; anyone else is offered the
  # folders a grant lets them write in and nothing above them.
  def library_folder_options
    options = VisibleLibrary.for(current_user, current_library).writable_folders.where(kind: nil).pluck(:path, :id)
    (library_role_writes? ? [[t("factorin_library.flash.folder_destination.library_root"), ""]] : []) + options
  end
end
