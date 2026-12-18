# frozen_string_literal: true

# Derives a prompt's or skill's requirement rows from its own frontmatter.
#
#   RequirementsProjector.apply!(prompt_item)   # a ContentItem of kind prompt
#   RequirementsProjector.apply!(skill_folder)  # a Folder of kind skill
#   RequirementsProjector.read(owner)           # the same, writing nothing
#
# The declaration (RequirementsDeclaration) is the only source of a file's
# requirements, and its ContentRequirement rows are the projection: one per
# reference, naming the skill or integration it resolves to, or nothing. The
# indexers call this on every save, whatever the surface, so a surface that
# writes the rows itself is a bug. The rows can be rebuilt from the files at
# any time (RequirementsProjector.rebuild!).
#
# A skill path resolves relative to the declaring prompt's folder, inside the
# declaring library, in every host. An integration reference is the host's to
# resolve (FactorinLibrary.config.resolve_integration), against integrations of
# its own. A host with no resolver has no integrations, so it skips them
# entirely, with no row and no issue: there is nothing for it to find, and a
# "missing" issue with a remove button would invite a person to strip a
# declaration another host still honors. The entry stays in the file as
# written.
#
# What a file declares that this host cannot use is an Issue, which the
# editor lists beside the pickers and which a person can remove from the file:
#
# - Missing: a well-formed reference to something not here (a path naming no
#   skill, an integration reference the host's resolver answers nil for). It
#   is an unresolved row, which anything acting on the requirements treats as
#   unmet.
# - Ignored: a reference that can never mean anything here (a malformed
#   entry, a field the file may not carry, a path that leaves the library).
#   It is not a row and blocks nothing; the rest of the file is used.
#
# An unreadable declaration (not JSON, another version) leaves the rows as
# they were: requirements are never erased on the strength of a file that
# cannot be read, and it blocks, since what the file needs is unknown.
class RequirementsProjector
  # The declaration field integrations are listed under, and the fields that
  # name integrations at all. An integration row's type is the host's
  # (FactorinLibrary.config.integration_type).
  INTEGRATIONS = "integrations"
  INTEGRATION_FIELDS = [INTEGRATIONS, "reference_for"].freeze

  Entry = Data.define(:requirement_type, :requirement, :reference, :key)

  # `field` is the declaration field it came from ("skills", "integrations",
  # …), nil for the whole declaration; `key` is what
  # RequirementsDeclaration#rewrite's `remove:` takes. A blocking issue is one
  # that leaves the file's requirements unmet.
  Issue = Data.define(:key, :field, :label, :reason, :blocking) do
    def message
      return "#{label} #{reason}" if field.nil?

      blocking ? "#{label}: #{reason}" : "#{label} is ignored: #{reason}"
    end
  end

  Result = Data.define(:status, :entries, :issues) do
    def skills = entries.filter_map { |entry| entry.requirement if entry.requirement_type == ContentRequirement::SKILL_TYPE }.uniq

    def integrations = entries.filter_map { |entry| entry.requirement if entry.requirement_type == FactorinLibrary.config.integration_type }.uniq

    def unreadable? = issues.any? { |issue| issue.key == RequirementsDeclaration::WHOLE }

    def blocking = issues.select(&:blocking)

    # What the editor shows beside the pickers.
    def diagnostics = issues.map(&:message)

    def resolved? = blocking.empty?
  end

  # The kind that declares, read off ContentKind like every other per-kind fact.
  PROMPT_KIND = ContentKind["prompt"].name

  def self.apply!(owner) = new(owner).apply!

  def self.read(owner) = new(owner).read

  # Every declaring file in the library, projected again.
  def self.rebuild!(library)
    Folder.active.skills.where(library: library).find_each { |skill| apply!(skill) }
    ContentItem.active.where(library: library, kind: PROMPT_KIND).find_each { |item| apply!(item) }
  end

  # A skill created, moved, renamed or restored can change what a path names:
  # every file in the library with an unresolved skill reference, or one
  # resolved to `skill_ids`, is projected again.
  def self.reresolve!(library_id, skill_ids: [])
    ContentRequirement.skills.where(library_id: library_id, requirement_id: [nil, *skill_ids])
      .includes(:content).map(&:content).compact.uniq
      .each { |owner| apply!(owner) unless owner.is_archived? }
  end

  # The frontmatter a declaring file carries: SKILL.md's for a skill, and for
  # a prompt the user_frontmatter its payload keeps beside the body
  # (ContentItem::Frontmatter), or a block still inside the body.
  def self.frontmatter_of(owner)
    return Skill.facade_from(owner).frontmatter.to_h if owner.is_a?(Folder)

    ContentKind[owner.kind].facade_class.facade_from(owner).frontmatter.to_h
  end

  def initialize(owner)
    @owner = owner
  end

  def apply!
    return clear! unless declaring?

    result = read
    write_rows!(result.entries) unless result.unreadable?
    result
  end

  def read
    declaration = RequirementsDeclaration.from_frontmatter(self.class.frontmatter_of(@owner), skill: skill?)
    problems = declaration.problems
    problems = problems.reject { |problem| INTEGRATION_FIELDS.include?(problem.field) } unless resolver
    issues = problems.map do |problem|
      Issue.new(problem.key, problem.field, problem.label, problem.reason, problem.key == RequirementsDeclaration::WHOLE)
    end
    entries = declaration.skill_paths.filter_map { |relative| skill_entry(relative, issues) }
    entries += declaration.integrations.map { |ref| integration_entry(ref, issues) } if resolver
    Result.new(status: declaration.status, entries: distinct(entries, issues), issues: issues)
  end

  private

  def skill? = @owner.is_a?(Folder)

  # What resolves an integration reference here, or nil in a host with no
  # integrations.
  def resolver = FactorinLibrary.config.resolve_integration

  # Asked of every saved note too, so it reads the kind off the row rather
  # than loading a facade.
  def declaring?
    skill? ? @owner.skill? && !@owner.is_archived? : @owner.kind == PROMPT_KIND && !@owner.is_archived?
  end

  # A path naming a skill, a missing one (an unresolved row and an issue), or
  # nil for a path that can never name one here (an issue alone).
  def skill_entry(relative, issues)
    key = RequirementsDeclaration::Problem.key_for("skills", {"path" => relative})
    path = SkillPath.resolve(@owner.folder&.path.to_s, relative)
    skill = Folder.active.skills.find_by(library_id: @owner.library_id, path: path)
    issues << Issue.new(key, "skills", relative, "not found, no such skill in this library", true) unless skill
    Entry.new(ContentRequirement::SKILL_TYPE, skill, relative, key)
  rescue SkillPath::OutsideRoot
    issues << Issue.new(key, "skills", relative, "not allowed, reference to a file outside this library", false)
    nil
  rescue ArgumentError
    issues << Issue.new(key, "skills", relative, "not found, no such skill folder", false)
    nil
  end

  # A reference the host's resolver answers, or a missing one (an unresolved
  # row and an issue).
  def integration_entry(ref, issues)
    key = RequirementsDeclaration::Problem.key_for(INTEGRATIONS, ref)
    locator, value = ref.first
    integration = resolver.call(ref)
    issues << Issue.new(key, INTEGRATIONS, "#{locator} #{value}", "no integration here matches it", true) unless integration
    Entry.new(FactorinLibrary.config.integration_type, integration, value, key)
  end

  # A row is keyed by its reference, so a URL written under two locators
  # (`catalog` and `mcp`) is one requirement: the first is used, and each
  # later one is ignored and listed, never dropped unseen.
  def distinct(entries, issues)
    entries.group_by(&:reference).values.map do |same|
      same.drop(1).each do |entry|
        issues.reject! { |issue| issue.key == entry.key }
        ref = JSON.parse(entry.key.delete_prefix("integrations:"))
        issues << Issue.new(entry.key, "integrations", RequirementsDeclaration::Problem.new(entry.key, "integrations", ref, nil).label,
          "names the same URL as another reference", false)
      end
      same.first
    end
  end

  # One row per reference: unchanged rows are left alone, so a save that
  # declares the same things writes nothing.
  def write_rows!(entries)
    ApplicationRecord.transaction do
      rows = @owner.content_requirements
      rows.where.not(reference: entries.map(&:reference)).delete_all
      entries.each do |entry|
        rows.find_or_initialize_by(reference: entry.reference).update!(library_id: @owner.library_id,
          requirement_type: entry.requirement_type, requirement_id: entry.requirement&.id)
      end
    end
    reset_associations!
  end

  # A file that cannot declare (a note, an archived file, a folder that is no
  # longer a skill) has no requirements.
  def clear!
    @owner.content_requirements.delete_all
    reset_associations!
    nil
  end

  def reset_associations!
    %i[content_requirements required_skills required_integrations].each do |name|
      @owner.association(name).reset if @owner.class.reflect_on_association(name)
    end
  end
end
