# frozen_string_literal: true

# What the shared write paths say happened, for a host that draws it.
#
# A manager writes a file and then announces it here; it never renders or
# broadcasts anything itself; a host that redraws something live subscribes,
# and one that draws nothing subscribes nothing. Announcing is not part of
# the write: the change is already saved, so a subscriber that raises is
# reported and the caller still gets its result. Durable work a change needs
# goes to a job, never to a subscriber.
#
#   library.tree_changed  library:       the tree's shape changed (a create,
#                                        a rename, a move)
#   library.item_changed  content_item:  one file changed in place
#   library.item_removed  content_item:  one file left the tree (an archive)
#   library.skill_recorded folder:,      a local write's whole-skill version
#                          version:      was recorded (RecordSkillVersionJob)
module LibraryChanges
  EVENTS = %w[tree_changed item_changed item_removed skill_recorded].freeze

  module_function

  def tree_changed(library:) = publish("tree_changed", library: library)

  def item_changed(content_item:) = publish("item_changed", content_item: content_item)

  def item_removed(content_item:) = publish("item_removed", content_item: content_item)

  def skill_recorded(folder:, version:) = publish("skill_recorded", folder: folder, version: version)

  def publish(event, **payload)
    ActiveSupport::Notifications.instrument("library.#{event}", payload)
  rescue => error
    Rails.error.report(error, handled: true, context: {event: event})
  end
end
