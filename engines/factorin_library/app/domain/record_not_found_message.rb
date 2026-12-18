# What a caller reads when a lookup misses. A `find` on a reachable scope
# raises with the scope's SQL in its message: the reachability subqueries,
# the grant join and the archive filter, which are no business of an AI app
# or an API client. They read only which row was not found.
#
# A RecordNotFound raised with a sentence of its own carries no model, and
# keeps its sentence.
module RecordNotFoundMessage
  # A file is what a person and a model call a content item.
  NOUNS = {"ContentItem" => "file"}.freeze

  def self.for(error)
    return error.message unless error.model && error.id

    noun = NOUNS.fetch(error.model) { error.model.underscore.humanize(capitalize: false) }
    "no #{noun} #{Array(error.id).join(", ")} in a library this connection reaches"
  end
end
