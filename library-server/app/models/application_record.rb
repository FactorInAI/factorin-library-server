# This host's record base. The shared models inherit ApplicationRecord, and
# each host supplies its own; this one adds nothing.
class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class
end
