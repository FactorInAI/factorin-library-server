# Form object for Skill file forms (add/edit individual files in a skill tree).
# Keeps the Skill domain facade clean from form concerns.
#
# Schema:
#   - directory: The folder within the skill tree (e.g. "references/", "scripts/")
#   - filename: The file name (e.g. "example.yml")
#   - body: The file content
#   - original_path: For edits, the original tree path used for lookup
class SkillFileForm
  attr_accessor :directory, :filename, :body, :original_path
  # The version of the file the form was opened on, posted back with the save
  # so that a save over a newer one is refused (VersionGuard).
  attr_accessor :base_version
  # The file the form was opened on, posted back beside it: the form finds
  # its file by path, which another file may have taken since
  # (StaleSaves#opened_on!).
  attr_accessor :base_item_id
  attr_reader :error_messages, :skill

  def initialize(attributes = {}, skill: nil, file_path: nil, content: nil, base_version: nil, base_item_id: nil)
    @skill = skill
    @error_messages = []
    @base_version = attributes[:base_version] || attributes["base_version"] || base_version
    @base_item_id = attributes[:base_item_id] || attributes["base_item_id"] || base_item_id

    if file_path.present? && attributes.empty?
      # Populate from existing file (show/edit initial load)
      @original_path = file_path
      parts = file_path.split("/")
      if parts.size > 1
        @directory = "#{parts[0..-2].join("/")}/"
        @filename = parts.last
      else
        @directory = ""
        @filename = file_path
      end
      @body = content || ""
    else
      # From form submission attributes or fresh new form
      # Blank is the skill root. The spec's suggested directories (references/,
      # scripts/, assets/) are offered, never imposed: a file goes where the
      # person opened the form from, and nowhere by default.
      @directory = attributes[:directory] || attributes["directory"] || ""
      @filename = attributes[:filename] || attributes["filename"] || ""
      @body = attributes[:body] || attributes["body"] || ""
      @original_path = attributes[:original_path] || attributes["original_path"] || ""
    end
  end

  def new_record?
    @original_path.blank?
  end

  def persisted?
    !new_record?
  end

  # The full path within the skill tree (directory + filename)
  def file_path
    "#{directory}#{filename}"
  end

  # Add validation error
  def add_error(message)
    @error_messages << message
  end

  # Errors object compatible with Rails forms
  class Errors
    def initialize(messages)
      @messages = messages
    end

    def any?
      @messages.any?
    end

    def count
      @messages.count
    end

    def full_messages
      @messages
    end
  end

  def errors
    Errors.new(@error_messages)
  end
end
