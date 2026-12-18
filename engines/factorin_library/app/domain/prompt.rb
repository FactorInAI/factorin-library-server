class Prompt < ContentItemFacade
  def self.kind
    "prompt"
  end

  def self.load_by_scope!(library:, path:)
    item = ContentItem.find_by_path(library, path, kind: kind)
    raise ActiveRecord::RecordNotFound, "No prompt at #{path.inspect}" unless item
    facade_from(item)
  end

  # Content and schemas from payload
  def body
    payload["body"]
  end

  def input_schema
    payload["input_schema"]
  end

  def output_schema
    payload["output_schema"]
  end

  # A host's own settings in the payload (how a host that runs prompts runs
  # this one), which the core keeps as written and never reads. A host
  # prepends to these through the :prompt load hook; PromptManager and
  # PromptSchemaV1 ask them, so naming Prompt has run the hook first. With
  # no hook, whatever a caller passes is kept under its own name, so a
  # payload written by one host survives an edit made through another.
  def self.initial_settings(**settings) = settings.compact.transform_keys(&:to_s)

  def self.setting_updates(**settings) = settings.compact.transform_keys(&:to_s)

  def self.validate_settings!(_payload) = true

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
      input_count: input_schema&.dig("properties")&.keys&.count || 0,
      output_count: output_schema&.dig("properties")&.keys&.count || 0,
      is_archived: item.is_archived,
      source: item.enclosing_mirror&.source.presence || "local",
      ai_status: item.ai_status
    }
  end

  # Concession for Rails routing helpers
  def to_param
    path
  end

  ActiveSupport.run_load_hooks(:prompt, self)
end
