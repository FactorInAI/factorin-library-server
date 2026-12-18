# frozen_string_literal: true

# Moving one kind of library content between folders, from the two places a
# form can ask for it: the drag-and-drop `move` action, and the folder selector
# on the edit form (`move_to_selected_folder`, called after a successful update).
#
# The three content controllers (notes, prompts, skills) share these. What
# actually differs between them is the service that does the move and where
# the thing currently lives — a content item's `folder_id` versus a skill
# folder's `parent_id` — so those are the two hooks the including controller
# defines:
#
#   move_service       — NoteManager, PromptManager, SkillManager
#   current_folder_id  — the id of the folder the resource is in now (nil = root)
#   move_id_key        — the keyword the service takes the id under: item_id
#                        for a content item (the default), skill_id for a skill
#
# Everything else follows from `controller_name`: NotesController moves @note
# with `note_params[:folder_id]` and calls `move_to_folder!(item_id: …)`.
# Requires FolderDestination (for `destination_folder`) and ContentItemControl
# (for the toast helpers).
module ContentMoving
  extend ActiveSupport::Concern

  def move
    folder = destination_folder(params[:folder_id])
    moved_from = library_page_path_for(moved_resource)
    move_resource_to!(folder)
    respond_to do |f|
      f.turbo_stream do
        render_move_turbo_stream(
          message: t("factorin_library.flash.content_moving.moved", kind: ContentItem.kind_label(moved_kind_name)),
          moved_from: moved_from,
          moved_to: library_page_path_in(folder, moved_resource.name)
        )
      end
    end
  rescue => e
    render_error_turbo_stream(message: move_refusal_message(e))
  end

  private

  def move_service
    raise NotImplementedError, "#{self.class} must define move_service"
  end

  def current_folder_id
    raise NotImplementedError, "#{self.class} must define current_folder_id"
  end

  # The folder chosen in the form's folder selector, resolved within the
  # current library (a foreign folder id 404s).
  def default_destination_folder_id = moved_resource_params[:folder_id]

  # The edit form submits folder_id alongside the content fields; an absent key
  # means the form had no selector, a blank value means library root.
  def move_to_selected_folder
    return unless moved_resource_params.key?(:folder_id)

    folder = destination_folder
    return if current_folder_id == folder&.id

    move_resource_to!(folder)
  end

  def move_id_key = :item_id

  def move_resource_to!(folder)
    move_service.move_to_folder!(move_id_key => moved_resource.id, :folder => folder, :user => current_user, :source => "editor")
  end

  # "note", "prompt", "skill".
  def moved_kind_name = controller_name.singularize

  def moved_resource = instance_variable_get("@#{moved_kind_name}")

  def moved_resource_params = send("#{moved_kind_name}_params")
end
