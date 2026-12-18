# This host's job base. The shared jobs inherit ApplicationJob, and each host
# supplies its own.
class ApplicationJob < ActiveJob::Base
end
