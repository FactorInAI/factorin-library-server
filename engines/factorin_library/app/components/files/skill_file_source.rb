# frozen_string_literal: true

# Where a file in a skill points, for Files::ViewerComponent: its library path
# under the skill, with the mode as a param. A relative link in it resolves
# inside the skill.
#
# A binary file in a skill downloads at the same URL shape, because its row IS
# an attachment: LibraryController sends mode=download for one to
# AttachmentsController while its page stays on the skill. A text file in a
# skill has no download action, so it offers none.
class Files::SkillFileSource
  # file_path: the file's path in the library, the skill's path included.
  def initialize(skill:, file_path:)
    @skill = skill
    @file_path = file_path
  end

  def download_url(binary: false)
    return nil unless binary

    LibraryPathBuilder.page_path(@file_path, library: @skill.library, mode: :download, download: true)
  end

  def mode_url(mode) = tree_url(tree_path, mode: mode)

  def edit_url = tree_url(tree_path, mode: :edit)

  # What is under a mirror is the repository's.
  def editable? = !@skill.folder.in_mirror?

  # The file's path inside the skill.
  def tree_path = @file_path.delete_prefix("#{@skill.path}/")

  def tree_url(path, mode: nil)
    LibraryPathBuilder.page_path(File.join(@skill.path, path), library: @skill.library, mode: mode)
  end

  def item = nil

  # The skill's own files wear the library's icon, no extension hue.
  def mono? = true
end
