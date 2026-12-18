class NoteForm < ContentItemForm
  attr_accessor :body, :license
  attr_reader :note

  def initialize(attributes = {}, note: nil)
    super(attributes, item: note)
    @note = note
    @body = attributes[:body] || attributes["body"] || note&.editable_body
    @license = note&.license # inherited from the folder; read-only here
  end

  private

  def item = @note
end
