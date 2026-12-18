# frozen_string_literal: true

# Writes what the requirement pickers chose into the file, as a new version.
#
#   gmail = {"catalog" => "https://factorin.com/integrations/gmail"}
#   RequirementsDeclarationWriter.write!(prompt_item, user:, integrations: [gmail], skills: [normalize_mail])
#   RequirementsDeclarationWriter.write!(skill_folder, user:, integrations: [gmail])
#
# The declaration in the file's frontmatter (RequirementsDeclaration) is the
# only source of requirements, so a form never writes a row: it writes the
# file, and the indexer projects the rows (RequirementsProjector). nil for
# either list leaves that half as it is.
#
# An integration is given as the reference the file writes (one locator and
# its URL, {"catalog" => "https://…"}), which the host makes from whatever it
# picked; a skill is written as the relative path from the declaring prompt's
# folder to its SKILL.md — so a skill must be in the same library. A skill
# declares integrations only. What the pickers cannot show is kept: an `api`
# or `mcp` reference, a reference this host does not resolve
# (FactorinLibrary.config.resolve_integration), a path that does not resolve, `reference_for`, and whatever
# the host ignored (RequirementsDeclaration#problems), in the author's words.
# Any of those goes only when `remove:` names it (RequirementsProjector::Issue
# #key), which is how the editor's remove button reaches the file.
#
# An emptied picker leaves an empty declaration rather than none.
#
# An unreadable declaration is never rewritten silently: the write is
# refused unless `remove:` names it, and then the pickers' choice replaces it.
# A mirrored skill's SKILL.md is upstream's, and so are its requirements: the
# write is refused.
class RequirementsDeclarationWriter
  class Unwritable < StandardError; end

  def self.write!(...) = new(...).write!

  def initialize(owner, user:, integrations: nil, skills: nil, remove: [], source: "editor")
    @owner = owner
    @user = user
    @integrations = integrations
    @skills = skills
    @remove = Array(remove).compact_blank
    @source = source
  end

  def write!
    current = RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(@owner), skill: skill?)
    raise Unwritable, "A mirrored skill requires what its repository's SKILL.md declares" if mirrored?
    if current.unreadable? && !@remove.include?(RequirementsDeclaration::WHOLE)
      raise Unwritable, "The requirement declaration #{current.errors.to_sentence}; fix the file or remove the declaration before changing its requirements"
    end

    integrations = kept_integrations(current)
    paths = kept_paths(current)
    # Nothing chosen differs from what the file says: no new version, and the
    # file keeps the form its author wrote it in.
    return if @remove.empty? && integrations == current.integrations && paths == current.skill_paths

    text = current.rewrite(integrations: integrations, skills: (paths unless skill?), remove: @remove)
    return if text == current.raw

    frontmatter = RequirementsDeclaration.write_into(RequirementsProjector.frontmatter_of(@owner), text)
    if skill?
      SkillManager.update!(skill_id: @owner.id, user: @user, extra_frontmatter: frontmatter, source: @source)
    else
      PromptManager.update!(item_id: @owner.id, user: @user, source: @source, **self.class.prompt_frontmatter_attrs(@owner, frontmatter))
    end
  end

  # What PromptManager.update! takes to give a prompt `frontmatter`. A prompt
  # whose frontmatter is still a block inside its body has that block moved
  # out, so the body no longer carries a second, stale copy for the
  # projector to fall back on once the stored one is cleared.
  def self.prompt_frontmatter_attrs(item, frontmatter)
    attrs = {user_frontmatter: frontmatter}
    payload = Prompt.facade_from(item).payload
    stored = payload["user_frontmatter"]
    return attrs if stored.is_a?(Hash) && stored.any?

    parsed = ContentItem::Frontmatter.parse(payload["body"].to_s)
    attrs[:body] = parsed[:body] if parsed[:user_frontmatter].any?
    attrs
  end

  private

  def skill? = @owner.is_a?(Folder)

  def mirrored? = skill? && @owner.contents_mirrored?

  def base_path = skill? ? @owner.path : @owner.folder&.path.to_s

  def kept_integrations(current)
    return current.integrations if @integrations.nil?

    unmatched = current.integrations.reject { |ref| known?(ref) }
    (unmatched + @integrations).uniq
  end

  # Whether the host resolves a reference the file holds, which the picker
  # shows and so may replace (FactorinLibrary.config.resolve_integration).
  # A host with no integrations knows none, and keeps them all.
  def known?(reference)
    resolver = FactorinLibrary.config.resolve_integration
    resolver ? resolver.call(reference).present? : false
  end

  def kept_paths(current)
    return current.skill_paths if @skills.nil?

    foreign = @skills.reject { |skill| skill.library_id == @owner.library_id }
    raise Unwritable, "#{foreign.map(&:name).to_sentence} is in another library; copy it here first" if foreign.any?

    unresolved = current.skill_paths.reject { |relative| resolves?(relative) }
    (unresolved + @skills.map { |skill| SkillPath.relative(base_path, skill.path) }).uniq
  end

  def resolves?(relative)
    Folder.active.skills.exists?(library_id: @owner.library_id, path: SkillPath.resolve(base_path, relative))
  rescue SkillPath::OutsideRoot, ArgumentError
    false
  end
end
