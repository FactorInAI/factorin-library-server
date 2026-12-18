# frozen_string_literal: true

# What was done to make a version, as the history's rows say it: "Created",
# "Edited", "Synced". One table for a content item's history and a skill's, so
# the same write reads the same verb on both: a sync from Git is "Synced"
# wherever it lands, and an edit is "Edited" whatever it was typed into.
module Versions::Verbs
  # Each source's verb, as its key under factorin_library.versions.verbs.
  BY_SOURCE = {
    "git" => :synced,
    "upload" => :uploaded,
    "rollback" => :rolled_back,
    "editor" => :edited,
    "mcp" => :edited,
    "api" => :edited,
    "drive" => :edited
  }.freeze

  def self.for(version)
    key = (version.version_number.to_i <= 1) ? :created : BY_SOURCE.fetch(version.source.to_s, :changed)
    I18n.t(key, scope: "factorin_library.versions.verbs")
  end
end
