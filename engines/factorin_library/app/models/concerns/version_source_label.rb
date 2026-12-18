# frozen_string_literal: true

# What a version's source reads as on a page: the surface it came through, in
# a word (Versions::SourceBadgeComponent). The core names its own surfaces; a
# host that writes through others names those by overriding #source_label
# through the version's load hook.
module VersionSourceLabel
  # Each source's word, by its key in the engine's locale
  # (factorin_library.version_sources).
  KEYS = {
    "system" => :system,
    "git" => :git,
    "upload" => :upload,
    "editor" => :editor,
    "mcp" => :mcp,
    # Seeding writes this source (ContentItemCopier). A seeded version is the
    # system's write and reads as one: it gets no label of its own.
    "copy_sync" => :system,
    "rollback" => :rollback
  }.freeze

  def self.for(source) = I18n.t("factorin_library.version_sources.#{KEYS.fetch(source.to_s, :unknown)}")

  def source_label = VersionSourceLabel.for(source)
end
