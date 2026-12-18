# frozen_string_literal: true

# The links under a folder that resolve to nothing: each file in its subtree
# the viewer reaches, with the references in its body that name nothing in
# the library, or nothing the viewer reaches (ContentLink.broken_for, as
# factorin_links reads them). Nothing is drawn when there are none.
class Folders::BrokenLinksComponent < FactorinLibrary::Component
  LIMIT = 50

  def initialize(folder:, user:, container_classes: Folders::LicenseFieldComponent::DEFAULT_CONTAINER_CLASSES)
    @folder = folder
    @user = user
    @container_classes = container_classes
  end

  attr_reader :folder, :container_classes

  def render? = folder&.persisted? && @user.present? && links.any?

  def links
    @links ||= ContentLink.broken_for(reachable.content_items.active, reachable.folders.active)
      .written_in(sources).includes(source_item: :folder).limit(LIMIT).to_a
      .sort_by { [it.source_item.path.downcase, it.reference] }
  end

  def source_path(link) = LibraryPathBuilder.page_path(link.source_item, library: folder.library)

  private

  def reachable = @reachable ||= ReachableLibraries.for(@user)

  # The files under the folder the viewer reaches.
  def sources
    under = Folder.active.where(library_id: folder.library_id)
      .where("path = ? OR path LIKE ?", folder.path, "#{Folder.sanitize_sql_like(folder.path)}/%")
    reachable.content_items.active.where(folder_id: under.select(:id))
  end
end
