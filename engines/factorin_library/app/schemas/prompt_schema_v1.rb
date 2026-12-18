# The shape of a prompt's payload: a Hash whose schemas, when present, are
# JSON Schema objects. Nothing else in it is the core's to refuse.
class PromptSchemaV1
  VERSION = "1.0"

  def self.validate!(payload)
    raise ArgumentError, "Payload must be a Hash" unless payload.is_a?(Hash)

    # A host's own settings are the host's to check (Prompt.validate_settings!).
    Prompt.validate_settings!(payload)

    # Validate schemas are Hashes if present
    if payload["input_schema"].present?
      raise ArgumentError, "input_schema must be a Hash" unless payload["input_schema"].is_a?(Hash)
      validate_schema_structure(payload["input_schema"], "input_schema")
    end

    if payload["output_schema"].present?
      raise ArgumentError, "output_schema must be a Hash" unless payload["output_schema"].is_a?(Hash)
      validate_schema_structure(payload["output_schema"], "output_schema")
    end

    true
  end

  class << self
    private

    def validate_schema_structure(schema, field_name)
      return if schema.empty?

      # Validate JSON Schema structure
      if schema["properties"].present?
        unless schema["properties"].is_a?(Hash)
          raise ArgumentError, "#{field_name}.properties must be an object"
        end
      end

      if schema["required"].present?
        unless schema["required"].is_a?(Array)
          raise ArgumentError, "#{field_name}.required must be an array"
        end
      end
    end
  end
end
