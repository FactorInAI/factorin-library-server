# frozen_string_literal: true

# Keeps declared skill paths true across a move or rename inside a library.
#
#   RequirementPathRewriter.around(moved, user: current_user) { skill_folder.update!(parent: other) }
#
# `moved` is the Folder (a skill or an ordinary folder) or the ContentItem
# being moved or renamed. Only a prompt declares skill paths, so the prompts a
# move can reach are the moved prompt, the prompts under a moved folder, and
# the prompts requiring a skill under it. Before the block runs, each one's
# resolved skill rows (ContentRequirement) say which skill every path names.
# After it, a path whose skill is still there but is now reached by another
# route is rewritten, each prompt as a new version. A path that named nothing
# before is left alone, and so is a prompt inside a mirror or one the mover's
# role does not let them edit, which then shows as unresolved: a prompt left
# out never refuses the move. A prompt under a mirror the host writes back is
# rewritten only as part of the move's own write to that mirror.
#
# A rewrite is written as `user`, the person who made the move. A move with no
# person behind it (a sync, a seed) writes it as the system.
class RequirementPathRewriter
  def self.around(moved, user: nil, &) = new(moved, user: user).around(&)

  def initialize(moved, user: nil)
    @moved = moved
    @user = user
  end

  def around
    before = snapshot
    result = yield
    rewrite!(before)
    result
  end

  private

  def library_id = @moved.library_id

  # {prompt => {relative path => skill id}}
  def snapshot
    prompts.to_h do |prompt|
      [prompt, prompt.content_requirements.skills.resolved.pluck(:reference, :requirement_id).to_h]
    end.reject { |_, resolved| resolved.empty? }
  end

  def prompts
    if @moved.is_a?(ContentItem)
      return (@moved.kind == Prompt.kind) ? [@moved] : []
    end

    prefix = @moved.path
    under = ["folders.path = ? OR folders.path LIKE ?", prefix, "#{Folder.sanitize_sql_like(prefix)}/%"]
    skill_ids = Folder.active.skills.where(library_id: library_id).where(under).pluck(:id)
    prompts = ContentItem.active.where(library_id: library_id, kind: Prompt.kind).joins(:folder).where(under).to_a
    prompts += ContentRequirement.skills.where(content_type: "ContentItem", requirement_id: skill_ids)
      .includes(:content).map(&:content)
    prompts.compact.uniq.reject(&:is_archived?)
  end

  def writable?(prompt)
    return false if prompt.read_only? || !MirrorReadOnly.joinable?(prompt)

    RoleGuard.permits?(prompt.library, :edit, actor: @user, record: prompt)
  end

  def rewrite!(before)
    before.each do |prompt, resolved|
      prompt.reload
      # Nor one under a mirror whose changes go to its repository, unless
      # the move itself is being written there: a rewrite saved to a
      # repository on its own would stay there when the move, or a rewrite
      # after it, is refused (MirrorReadOnly.joinable?).
      next if prompt.is_archived?
      # Nor one the mover may not edit: its write would be refused, and the
      # refusal would take the whole move with it. It is projected again
      # instead, so a path the move broke shows unresolved.
      unless writable?(prompt)
        RequirementsProjector.apply!(prompt)
        next
      end

      frontmatter = RequirementsProjector.frontmatter_of(prompt)
      declaration = RequirementsDeclaration.from_frontmatter(frontmatter, skill: false)
      next if declaration.absent? || declaration.unreadable?

      base = prompt.folder&.path.to_s
      paths = declaration.skill_paths.map do |relative|
        skill = Folder.active.find_by(id: resolved[relative])
        skill ? SkillPath.relative(base, skill.path) : relative
      end
      next if paths == declaration.skill_paths

      text = declaration.rewrite(skills: paths)
      PromptManager.update!(item_id: prompt.id, user: @user, source: @user ? "editor" : "system",
        message: "Kept a required skill's path true after a move",
        **RequirementsDeclarationWriter.prompt_frontmatter_attrs(prompt, RequirementsDeclaration.write_into(frontmatter, text)))
    end
  end
end
