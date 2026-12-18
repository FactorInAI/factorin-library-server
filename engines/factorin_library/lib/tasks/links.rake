# frozen_string_literal: true

namespace :links do
  # Projects every note's and prompt's content_links from the links its body
  # writes, and every file's search document from its current version, in
  # every library. Both are only ever projections of the files, so this is
  # safe to run at any time, and more than once.
  desc "Rebuild content_links and content_search_documents from every file"
  task rebuild: :environment do
    Library.find_each do |library|
      ContentSearchDocument.rebuild!(library)
      LinkProjector.rebuild!(library)
    end
    puts "#{ContentLink.count} links, #{ContentLink.broken.count} broken; #{ContentSearchDocument.count} search documents"
  end
end
