class SkillForm < ContentItemForm
  attr_accessor :description, :body, :license
  attr_reader :skill

  def initialize(attributes = {}, skill: nil)
    super(attributes, item: skill)
    @skill = skill
    # A skill IS a folder; the form's folder selection is its parent folder.
    @folder_id ||= skill&.folder&.parent_id
    @description = attributes[:description] || attributes["description"] || skill&.description
    @body = attributes[:body] || attributes["body"] || skill&.body
    # The row's own license — upstream's frontmatter first, then the folder
    # column — never the inherited one, for the reason FolderForm gives: a
    # seeded inherited value would be written onto the row on the first save.
    @license = attributes[:license] || attributes["license"] || skill&.own_license
  end

  private

  def item = @skill
end
