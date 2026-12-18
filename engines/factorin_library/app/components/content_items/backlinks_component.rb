# frozen_string_literal: true

# "Linked from": the files whose bodies link to this one (a file, or a skill,
# which a link to its SKILL.md names), as the link table (ContentLink) last
# read them, cut to what the viewer reaches. A file they cannot read is never
# listed.
class ContentItems::BacklinksComponent < FactorinLibrary::Component
  LIMIT = 50

  def initialize(item:, user:, container_classes: Folders::LicenseFieldComponent::DEFAULT_CONTAINER_CLASSES)
    @item = item
    @user = user
    @container_classes = container_classes
  end

  attr_reader :item, :container_classes

  def render? = item&.persisted? && @user.present?

  # The linking files, each once however many of its links name this one,
  # by path.
  def sources
    @sources ||= ReachableLibraries.for(@user).content_items.active
      .where(id: ContentLink.to(item).select(:source_id))
      .left_joins(:folder)
      .order(Arel.sql("lower(concat_ws('/', folders.path, content_items.name))"), :id)
      .preload(:folder).limit(LIMIT).to_a
  end

  def source_path(source) = LibraryPathBuilder.page_path(source, library: item.library)
end
