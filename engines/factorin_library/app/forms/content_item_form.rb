# Base class for content item form objects (NoteForm, PromptForm, SkillForm).
# Centralizes the name/folder fields and the Rails form interface
# that all three forms share identically.
class ContentItemForm
  attr_accessor :name, :folder_id
  # The version the form was opened on, posted back with the save so that a
  # save over a newer one is refused (VersionGuard). Nil for a new item, and
  # for one with no versions of its own.
  attr_accessor :base_version
  # The file the form was opened on, posted back beside base_version: the
  # form's address is a path, which another file may have taken since
  # (StaleSaves#opened_on!).
  attr_accessor :base_item_id
  attr_reader :error_messages

  def initialize(attributes = {}, item: nil)
    @error_messages = []
    @name = attributes[:name] || attributes["name"] || item&.name
    # Skills are folders themselves, so their facade exposes no folder_id;
    # SkillForm derives it from the folder's parent instead.
    @folder_id = attributes[:folder_id] || attributes["folder_id"] ||
      (item.folder_id if item.respond_to?(:folder_id))
    @base_version = attributes[:base_version] || attributes["base_version"] ||
      (item.item.current_version&.version_number if item.respond_to?(:item) && item.item.is_a?(ContentItem))
    @base_item_id = attributes[:base_item_id] || attributes["base_item_id"] ||
      (item.item.id if item.respond_to?(:item) && item.item.is_a?(ContentItem))
  end

  def new_record? = item.nil?

  def persisted? = !new_record?

  def add_error(message)
    @error_messages << message
  end

  def to_param
    item&.to_param
  end

  def errors
    Errors.new(@error_messages)
  end

  class Errors
    def initialize(messages)
      @messages = messages
    end

    def any? = @messages.any?

    def count = @messages.count

    def full_messages = @messages
  end

  private

  # Subclasses expose their item via a reader; this lets the base class methods
  # (new_record?, to_param) work without knowing the specific ivar name.
  def item
    nil
  end
end
