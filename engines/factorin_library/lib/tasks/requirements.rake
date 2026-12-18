# frozen_string_literal: true

namespace :requirements do
  # Projects every prompt's and skill's content_requirements from its file's
  # declaration, in every library. The rows are only ever a projection of the
  # files, so this is safe to run at any time, and more than once.
  desc "Rebuild content_requirements from every file's declaration"
  task rebuild: :environment do
    Library.find_each { |library| RequirementsProjector.rebuild!(library) }
    puts "#{ContentRequirement.count} requirements, #{ContentRequirement.unresolved.count} unresolved"
  end
end
