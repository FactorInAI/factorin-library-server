# frozen_string_literal: true

# Something that happened in a library and wrote no version of a file: a
# file, a folder or a skill archived, brought back, moved or renamed, or a
# mirror brought to another commit. The activity feed (LibraryActivity) lists these beside the
# versions, which say the rest.
#
# Written by the service that makes the change, in its transaction, with who
# did it and the surface it came through as a version carries them. One row is
# one act: a folder archived with everything in it is the folder's row alone,
# and a sync is the mirror's, however many files it brought. A move or a
# rename keeps the path it had and the path it took (`from_path`, `to_path`),
# since the record's own path follows it on: a folder's row alone, as for an
# archive, and recorded where every move and rename passes (LinkRewriter).
#
# What a host knows about the writer beyond the user and the source is the
# host's, as on ContentVersion: `attribution` is passed down unread, and a
# host that records it prepends to .attribution_columns through the
# :library_event load hook.
class LibraryEvent < ApplicationRecord
  include VersionSourceLabel

  self.implicit_order_column = "created_at"

  ACTIONS = %w[archived restored synced moved renamed].freeze

  belongs_to :library
  # What it happened to: one of the two.
  belongs_to :content_item, optional: true
  belongs_to :folder, optional: true
  belongs_to :user, optional: true

  validates :action, inclusion: {in: ACTIONS}
  validates :source, inclusion: {in: ContentVersion::SOURCES}

  # record: the ContentItem or Folder it happened to. A write that names no
  # surface is the system's. from:, to: the paths of a move or a rename.
  def self.record!(action, record, user: nil, source: nil, attribution: nil, from: nil, to: nil)
    subject = record.is_a?(Folder) ? {folder: record} : {content_item: record}
    create!(action: action, library: record.library, user: user, source: source.presence || "system",
      from_path: from, to_path: to, **subject, **attribution_columns(attribution))
  end

  # A move or a rename: the act of changing a path, as against what happened
  # at one.
  def path_change? = from_path.present?

  # The columns an event takes from the host's attribution of its writer. The
  # core records none.
  def self.attribution_columns(_attribution) = {}

  # What a feed's rows read besides the event and its subject, loaded with
  # them. The subject is the feed's to load, for who is reading
  # (LibraryActivity).
  def self.feed_preloads = [:user]

  def subject = content_item || folder

  # Host additions.
  ActiveSupport.run_load_hooks(:library_event, self)
end
