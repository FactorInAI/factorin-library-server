# A prompt's fields on its page: a note's, plus its schemas. What a host keeps
# in a prompt besides comes in through the :prompt_form load hook.
class PromptForm < ContentItemForm
  attr_accessor :body, :input_schema, :output_schema, :license
  # The skill picker as the form posted it, nil on a form that has not been
  # posted: what the page a refused save comes back to draws the picker from.
  attr_accessor :skill_requirement_ids
  attr_reader :prompt

  def initialize(attributes = {}, prompt: nil)
    super(attributes, item: prompt)
    @prompt = prompt
    @body = attributes[:body] || attributes["body"] || prompt&.editable_body
    @license = prompt&.license # inherited from the folder; read-only here
    @input_schema = attributes[:input_schema] || attributes["input_schema"] || prompt&.input_schema
    @output_schema = attributes[:output_schema] || attributes["output_schema"] || prompt&.output_schema
    @skill_requirement_ids = attributes[:skill_requirement_ids] || attributes["skill_requirement_ids"]
  end

  private

  def item = @prompt

  ActiveSupport.run_load_hooks(:prompt_form, self)
end
