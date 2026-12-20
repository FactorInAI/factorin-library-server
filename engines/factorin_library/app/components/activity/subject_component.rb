# frozen_string_literal: true

# What an entry of the activity feed is about: the path of a file, a folder or
# a skill, linked to its page. One that is archived has no page, so its path
# stands alone. label: the path to show instead of its path now (a move's
# destination at the time).
class Activity::SubjectComponent < FactorinLibrary::Component
  def initialize(record:, label: nil)
    @record = record
    @label = label
  end

  def call
    path = tag.span(@label || @record.path)
    return path if @record.is_archived?

    link_to(path, LibraryPathBuilder.page_path(@record, library: @record.library), class: "action-link",
      data: {turbo_frame: "main_content", turbo_action: "advance"})
  end
end
