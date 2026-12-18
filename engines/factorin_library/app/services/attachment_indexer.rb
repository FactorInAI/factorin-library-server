class AttachmentIndexer < ContentIndexerBase
  def self.kind = Attachment.kind

  def self.facade_class = Attachment

  def self.index_class = AttachmentIndex
end
