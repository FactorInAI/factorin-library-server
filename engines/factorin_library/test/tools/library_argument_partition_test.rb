# frozen_string_literal: true

require "test_helper"

# An id in a tool call is an address; `library` is the address of last resort.
# A tool carries `library` if and only if there is a valid call to it that
# contains no id at all — which is mechanically checkable against the schema:
# `library` is present exactly when nothing in a tool's `required:` list is an
# id. On a tool that requires one the argument would be dead in every
# invocation; on the rest it is the only way to say where a row should go.
#
# A guard over the whole manifest, so a new tool cannot quietly break the
# rule. The library's own tools are held to the partition here; the schema
# rules hold for every tool a host's endpoints can serve
# (FactorinLibrary::ToolRegistry.every, which is LIBRARY and whatever the host
# registered).
class LibraryArgumentPartitionTest < ActiveSupport::TestCase
  ID_ARGUMENT = /(\A|_)id\z/

  # The shelf itself takes nothing: it is the tool that answers what `library`
  # may be, so an argument naming one would be circular.
  EXEMPT = [Libraries::ListTool].freeze

  def requires_id?(tool) = Array(tool.input_schema.to_h[:required]).any? { |name| name.to_s.match?(ID_ARGUMENT) }

  test "a library tool takes `library` exactly when no id is required" do
    (FactorinLibrary::ToolRegistry::LIBRARY - EXEMPT).each do |tool|
      takes_library = (tool.input_schema.to_h[:properties] || {}).key?(:library)

      if requires_id?(tool)
        refute takes_library, "#{tool.tool_name} requires an id, so `library` would be dead on every call"
      else
        assert takes_library, "#{tool.tool_name} can be called with no id, so it needs `library` to say where"
      end
    end
  end

  # factorin_read takes an id or a path, so a read that finds something
  # requires no id. factorin_history and factorin_links find nothing: they
  # list the versions of one file, and its links, by the id a read printed.
  test "every library read but a file's history and links can be called with no id" do
    reads = (FactorinLibrary::ToolRegistry::LIBRARY - EXEMPT).select { it.to_h.dig(:annotations, :readOnlyHint) }
    assert_not_empty reads
    assert_equal ["factorin_history", "factorin_links"], reads.select { requires_id?(it) }.map(&:tool_name).sort
  end

  # Revise, move and archive act on a row by its id, and a history and links
  # are one file's; the other reads, create and an attachment's write (which
  # creates when given no id) take `library`.
  test "the partition is five with an id and six with `library`" do
    with_id, with_library = (FactorinLibrary::ToolRegistry::LIBRARY - EXEMPT).partition { requires_id?(it) }
    assert_equal 5, with_id.size
    assert_equal 6, with_library.size
  end

  # A schema that is not closed lets an unknown argument through to the tool's
  # keyword list, where it raises and the gem answers "Internal error". Closed,
  # the gem refuses it by name before the tool runs, as a result the model can
  # correct.
  test "every input schema is closed" do
    FactorinLibrary::ToolRegistry.every.each do |tool|
      assert_equal false, tool.input_schema.to_h[:additionalProperties],
        "#{tool.tool_name} accepts arguments its schema does not name"
    end
  end

  test "no tool still speaks the old names" do
    FactorinLibrary::ToolRegistry.every.each do |tool|
      properties = (tool.input_schema.to_h[:properties] || {}).keys.map(&:to_s)
      assert_empty properties & %w[library_id library_slug workspace_slug],
        "#{tool.tool_name} still takes a library argument by its old name"
    end
  end
end
