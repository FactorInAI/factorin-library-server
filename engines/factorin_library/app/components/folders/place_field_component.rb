# frozen_string_literal: true

# Folder picker for content forms: a select over the account's real folder
# rows, submitting folder_id (blank = library root). Skill folders and their
# subtrees are excluded — library items cannot live inside a skill.
class Folders::PlaceFieldComponent < FactorinLibrary::Component
  # exclude: a folder that must not appear as a destination — itself, when the
  # thing being placed *is* a folder. Its subtree goes with it: a folder cannot
  # be moved inside itself, and offering the move only to have the model refuse
  # it is a worse way to say so.
  # member / viewer: who is looking. With a viewer, the offer is what that
  # person may write into (VisibleLibrary); without one, a member whose role
  # reaches the whole library is offered all of it.
  def initialize(form:, library:, value: nil, field: :folder_id, readonly: false,
    exclude: nil, container_classes: "", member: true, viewer: nil)
    @form = form
    @library = library
    @value = value
    @field = field
    @readonly = readonly
    @exclude = exclude
    @container_classes = container_classes
    @member = member
    @viewer = viewer
  end

  attr_reader :form, :library, :value, :field, :readonly, :exclude, :container_classes, :viewer

  def member? = !!@member

  # [path, id] option pairs, path-sorted so the select reads like the tree.
  # Skill subtrees are pruned by path prefix — cheaper than walking parents.
  def folder_options
    @folder_options ||= begin
      folders = offered_folders.to_a
      pruned = folders.select(&:skill?).map { |folder| "#{folder.path}/" }
      pruned << "#{exclude.path}/" if exclude

      folders
        .reject(&:skill?)
        .reject { |folder| folder.id == exclude&.id }
        .reject { |folder| pruned.any? { |prefix| folder.path.start_with?(prefix) } }
        .map { |folder| [folder.path, folder.id] }
    end
  end

  # Built for whoever is looking, never for the library
  # (VisibleLibrary#writable_folders): a member whose library role does not
  # write is handed the folders a grant lets them file things into, and not
  # the name of anything else in the library, which the select would
  # otherwise print in full.
  def offered_folders
    return visible_library.writable_folders if viewer
    return library.folders.active.order(:path) if member?

    Folder.none
  end

  # The library root is nobody's grant (a LibraryGrant never sits there), so
  # the select offers it only to a member whose library role writes.
  def root_offered?
    return visible_library.writable_root_ids.nil? if viewer

    member?
  end

  def visible_library = @visible_library ||= VisibleLibrary.for(viewer, library)

  def selected_path
    folder_options.find { |_, id| id == value }&.first
  end
end
