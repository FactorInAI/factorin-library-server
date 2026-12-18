class ComputeContentVersionDiffJob < ApplicationJob
  queue_as :default

  def perform(content_version_id)
    # A mirror sync's prune and a kind change on sync destroy the item
    # outright, versions and all. One that lands between enqueue and perform
    # leaves nothing to diff.
    version = ContentVersion.find_by(id: content_version_id)
    item = version&.content_item
    return unless item
    return if version.diff.present? # already computed (retry safety)

    previous = item.content_versions
      .where("version_number < ?", version.version_number)
      .order(version_number: :desc)
      .first

    diff = ContentVersionDiffBuilder.call(
      previous_version: previous,
      current_version: version
    )

    version.update_columns(diff: diff)
  end
end
