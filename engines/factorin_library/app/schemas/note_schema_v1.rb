class NoteSchemaV1
  VERSION = "1.0"

  def self.validate!(payload)
    raise ArgumentError, "Payload must be a Hash" unless payload.is_a?(Hash)
    true
  end
end
