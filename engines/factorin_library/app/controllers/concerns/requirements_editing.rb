# frozen_string_literal: true

# What a requirements picker's remove buttons ask on save: the entries a
# file declares that this library cannot use (RequirementsProjector::Issue
# #key), taken out of the file. A requirement decides what work started from
# the file has to have, which is the library role's to change, so a custom
# member's save never changes it, whatever a grant lets them edit
# (viewer_member).
module RequirementsEditing
  extend ActiveSupport::Concern

  private

  def removed_requirements(scope)
    return [] unless viewer_member

    Array(params.dig(scope, :remove_requirements)).grep(String).compact_blank
  end
end
