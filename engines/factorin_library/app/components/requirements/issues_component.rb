# frozen_string_literal: true

# What a prompt's or skill's requirement declaration says that this library
# cannot use, listed under the picker it belongs to (RequirementsProjector
# Issue). Each is one of two kinds:
#
# - Missing: it names a skill or integration that is not here, and a host
#   that runs the file refuses it until it is added or removed. An
#   unreadable declaration is refused the same way.
# - Ignored: it can never mean anything here, does nothing, and is listed so
#   it is not dropped silently.
#
# In the editor each has a remove button, which names it in
# `scope[remove_requirements][]`; the save takes it out of the file
# (RequirementsDeclarationWriter). Nothing leaves the file otherwise.
#
# `section` picks the list: :skills is a prompt's skill paths, and
# :integrations everything else it declares. A skill has one section, so it
# lists all of them.
class Requirements::IssuesComponent < FactorinLibrary::Component
  def initialize(owner:, section:, scope:, readonly: false)
    @owner = owner
    @section = section
    @scope = scope
    @readonly = readonly
  end

  attr_reader :scope, :readonly

  def render? = issues.any?

  def issues
    return [] unless @owner

    @issues ||= RequirementsProjector.read(@owner).issues.select do |issue|
      @owner.is_a?(Folder) || (@section == :skills) == (issue.field == "skills")
    end
  end

  def badge(issue)
    return I18n.t("factorin_library.requirements.issues.unreadable") if whole?(issue)

    I18n.t(issue.blocking ? "factorin_library.requirements.issues.missing" : "factorin_library.requirements.issues.ignored")
  end

  def badge_classes(issue)
    issue.blocking ? "bg-warning-container text-warning border-warning/20" : "bg-muted text-muted-foreground border-border"
  end

  # The whole declaration reads as a sentence; an entry is its label, then why.
  def whole?(issue) = issue.field.nil?

  def explanation(issue)
    whole?(issue) ? I18n.t("factorin_library.requirements.issues.unreadable_explanation", message: issue.message) : issue.reason.upcase_first
  end
end
