# frozen_string_literal: true

# Everything a prompt and the skills used with it need, read from the files.
#
#   closure = RequirementsClosure.new(prompt_item: item, skills: [picked_folder])
#   closure.skills       # the skills given, plus the skills the prompt declares
#   closure.integrations # what the prompt and each of those skills declares
#   closure.problems     # ["Triage.md requires x/SKILL.md: not found, no such skill in this library"]
#
# One level deep: a prompt requires skills and integrations, and a skill
# requires integrations only. Each file is read as it stands now
# (RequirementsProjector.read), so a host that freezes what a use of them
# needs freezes what the files say now. A problem is a blocking issue
# (RequirementsProjector::Issue): an unreadable declaration, or a reference to
# a skill or integration that is not here. A host refuses the use on any of
# them, naming it; what a file declares that is ignored refuses nothing. Skills
# a host attaches on its own are not read: they add documentation only.
class RequirementsClosure
  attr_reader :skills, :integrations, :problems

  def initialize(prompt_item: nil, skills: [])
    @skills = []
    @integrations = []
    @problems = []
    @skills.concat(read(prompt_item)&.skills.to_a) if prompt_item&.kind == Prompt.kind
    @skills.concat(skills.compact)
    @skills.uniq!(&:id)
    @skills.each { |skill| read(skill) }
    @integrations.uniq!(&:id)
  end

  def ok? = problems.empty?

  private

  def read(owner)
    result = RequirementsProjector.read(owner)
    result.blocking.each do |issue|
      @problems << (issue.field ? "#{owner.name} requires #{issue.message}" : "#{owner.name}: #{issue.message}")
    end
    return if result.unreadable?

    @integrations.concat(result.integrations)
    result
  end
end
