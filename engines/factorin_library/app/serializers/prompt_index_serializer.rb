# A prompt's index row as JSON, for the prompt picker's search.
class PromptIndexSerializer
  def initialize(prompt_index)
    @prompt_index = prompt_index
  end

  def as_json(*) = attributes

  # A host adds what it keeps on the index row through the
  # :prompt_index_serializer load hook, over this.
  def attributes
    {
      id: prompt_index.id,
      content_item_id: prompt_index.content_item_id,
      name: prompt_index.name,
      # Where it sits in the library. Named library_path because `path` in the
      # search response is already the *URL* the picker fetches — two different
      # meanings that would otherwise collide on one key.
      library_path: prompt_index.path,
      input_count: prompt_index.input_count,
      output_count: prompt_index.output_count,
      created_at: prompt_index.created_at
    }
  end

  private

  attr_reader :prompt_index

  ActiveSupport.run_load_hooks(:prompt_index_serializer, self)
end
