# frozen_string_literal: true

# Where a version came from, in a word: "Editor", "Upload", "Git import", or
# whatever the record says of itself (#source_label, VersionSourceLabel, which
# a host extends with its own surfaces through the version's load hook). A
# caller with a record that has no #source_label passes the `label:` instead.
#
# One tone, not ten. A source is provenance, and provenance is the second
# thing you want to know about a version, never the first: a row of pastel
# badges down the history pane says in color what the label already says in
# words.
class Versions::SourceBadgeComponent < FactorinLibrary::Component
  TONE = "bg-muted text-muted-foreground"

  BADGE_CLASSES = "inline-flex items-center rounded-full px-2 py-0.5 text-body-sm font-medium whitespace-nowrap #{TONE}"

  # record: a version, or anything else answering #source_label.
  # variant: "badge" for the pill; plain text otherwise.
  def initialize(record: nil, label: nil, variant: nil)
    @record = record
    @label = label
    @variant = variant
  end

  def label
    return @label if @label
    @record ? @record.source_label : VersionSourceLabel.for(nil)
  end

  def call
    tag.span(label, class: (BADGE_CLASSES if @variant.to_s == "badge"))
  end
end
