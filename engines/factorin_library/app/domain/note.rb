class Note < ContentItemFacade
  def self.kind = "note"

  def self.load_by_scope!(library:, path:)
    item = ContentItem.find_by_path(library, path, kind: kind)
    raise ActiveRecord::RecordNotFound, "No note at #{path.inspect}" unless item
    facade_from(item)
  end

  def body
    payload["body"]
  end

  def extract_index
    return false unless item.present? && payload.present?

    {
      content_item_id: item.id,
      created_at: item.created_at,
      updated_at: item.updated_at,
      library_id: item.library_id,
      folder_id: item.folder_id,
      name: item.name,
      path: item.path,
      is_archived: item.is_archived,
      source: item.enclosing_mirror&.source.presence || "local",
      ai_status: item.ai_status
    }
  end

  def to_param
    path
  end
end
