# frozen_string_literal: true

namespace :versions do
  # Computes the diff of every note and prompt version that has none.
  #
  # A diff reads the file as it is served (ContentVersionDiffBuilder), so a
  # save that changed only its frontmatter (a requirement, an Added
  # frontmatter key) has one too. It writes only a diff that is missing, so it
  # is safe to run more than once, and runs each one here, in this process.
  # DRY_RUN=1 counts them and writes nothing.
  desc "Compute the diff of every note and prompt version that has none"
  task fill_diffs: :environment do
    dry_run = ENV["DRY_RUN"].present?
    missing = -> { ContentVersion.where.not(source: nil).where(diff: nil).joins(:content_item).where(content_items: {kind: %w[note prompt]}) }

    if dry_run
      puts "#{missing.call.count} to fill (DRY_RUN)"
      next
    end

    filled = 0
    missing.call.in_batches(of: 500) do |batch|
      batch.pluck(:id).each do |id|
        ComputeContentVersionDiffJob.perform_now(id)
        filled += 1
      end
    end
    puts "#{filled} computed, #{missing.call.count} with nothing to show"
  end
end
