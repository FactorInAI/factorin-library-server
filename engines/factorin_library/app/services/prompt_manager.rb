class PromptManager
  include ContentItemManager::Base

  def self.kind = "prompt"

  def self.indexer_class = PromptIndexer

  def self.facade_class = Prompt

  def self.schema_class = PromptSchemaV1

  # A prompt is a note with a calling convention: the same body, plus the
  # schemas a caller fills and reads. Every key is written on create so a
  # prompt always answers those questions, even with nothing filled in. Any
  # other keyword is a host's setting (Prompt.initial_settings).
  def self.initial_payload_for(item:, body: nil, input_schema: nil,
    output_schema: nil, user_frontmatter: {}, **settings)
    payload = {
      "body" => body.presence || "",
      "input_schema" => input_schema || {},
      "output_schema" => output_schema || {}
    }.merge(Prompt.initial_settings(**settings))
    payload["user_frontmatter"] = user_frontmatter if user_frontmatter.present?
    payload
  end

  def self.payload_updates_for(body: nil, input_schema: nil, output_schema: nil,
    user_frontmatter: nil, **settings)
    updates = {}
    updates["body"] = body unless body.nil?
    updates["input_schema"] = input_schema unless input_schema.nil?
    updates["output_schema"] = output_schema unless output_schema.nil?
    updates.merge!(Prompt.setting_updates(**settings))
    updates["user_frontmatter"] = user_frontmatter.presence unless user_frontmatter.nil?
    updates
  end
end
