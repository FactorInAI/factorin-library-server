class NoteManager
  include ContentItemManager::Base

  def self.kind = "note"

  def self.indexer_class = NoteIndexer

  def self.facade_class = Note

  def self.schema_class = NoteSchemaV1

  def self.initial_payload_for(item:, body: nil, user_frontmatter: {})
    payload = {"body" => body.presence || ""}
    payload["user_frontmatter"] = user_frontmatter if user_frontmatter.present?
    payload
  end

  def self.payload_updates_for(body: nil, user_frontmatter: nil)
    updates = {}
    updates["body"] = body unless body.nil?
    updates["user_frontmatter"] = user_frontmatter.presence unless user_frontmatter.nil?
    updates
  end
end
