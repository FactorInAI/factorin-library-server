class AttachmentForm < ContentItemForm
  attr_accessor :body, :license
  attr_reader :attachment

  def initialize(attributes = {}, attachment: nil)
    super(attributes, item: attachment)
    @attachment = attachment
    @body = attributes[:body] || attributes["body"] || attachment&.text
    @license = attachment&.license # inherited from the folder; read-only here
  end

  private

  def item = @attachment
end
