# A folder's own fields. Not a ContentItemForm subclass: a folder is the place
# half of the library, so it has no body, no frontmatter and no kind to convert
# between — what it has is a name and the license it sets for everything inside
# it.
class FolderForm
  attr_accessor :name, :license, :folder_id
  attr_reader :folder

  def initialize(attributes = {}, folder: nil)
    @folder = folder
    @name = attributes[:name] || attributes["name"] || folder&.name
    # A folder is placed by its parent, the way a skill is.
    @folder_id = attributes[:folder_id] || attributes["folder_id"] || folder&.parent_id
    # The row's OWN license, not Folder#effective_license: the form is what
    # gets submitted, and seeding it with an inherited value would copy the
    # ancestor's license onto this row on the first save. The page shows the
    # inherited value beside the field instead (Folders::PageComponent).
    @license = attributes[:license] || attributes["license"] || folder&.license
  end

  def new_record? = folder.nil?

  def persisted? = !new_record?

  def to_param = folder&.to_param
end
