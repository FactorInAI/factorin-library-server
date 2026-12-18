# frozen_string_literal: true

# A skill downloads as a dependency bundle (DependencyBundleExporter): its own
# tree under one top-level directory, as a folder downloads, plus every skill
# it requires beside it. A skill that requires nothing exports exactly its
# own tree.
class SkillExporter
  def initialize(skill:, user:)
    @skill = skill
    @user = user
  end

  def call
    DependencyBundleExporter.call(root: @skill.folder, user: @user).zip
  end
end
