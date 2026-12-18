require "test_helper"

# The names and descriptions a model reads when it decides whether we are what
# the person meant.
#
# A connector's tools are offered alongside the host's own features, and the
# host wrote the window. An AI app may ship a Library of its own, persistent,
# searchable files, our idea exactly, so a tool called library_write argues for
# that word against the product that owns the surface, and loses. The namespace
# is the argument we cannot lose: nobody else ships a FactorIn.
#
# Every case reads FactorinLibrary::ToolRegistry.every: the library's own tools
# and whatever the host registered beside them, so a host's tools are held to
# the same names as the library's.
class ToolNamingTest < ActiveSupport::TestCase
  NAMESPACE = FactorinLibrary::Brand::MCP_TOOL_NAMESPACE

  # Every tool, not just the library's: a host's tool is read by a model too,
  # and a bare noun is exactly what a coding host already has one of.
  test "every registered tool is namespaced to the brand" do
    FactorinLibrary::ToolRegistry.every.each do |tool|
      assert tool.tool_name.start_with?(NAMESPACE),
        "#{tool.tool_name} is not namespaced — a model cannot tell it from its host's own tools"
    end
  end

  # The prefix is declared once, by the macro, so no tool can spell it for
  # itself and drift. Nothing fails when one does — the model just picks the
  # host's tool instead.
  test "no tool spells the namespace out for itself" do
    tools = File.expand_path("../../app/tools", __dir__)
    tool_files = Dir["#{tools}/**/*.rb"] - ["#{tools}/factorin_library/tool.rb"]

    assert_not_empty tool_files
    tool_files.each do |path|
      refute_match(/^\s*tool_name\s/, File.read(path),
        "#{path} calls tool_name directly instead of namespaced_tool_name")
    end
  end

  # The one register where the brand qualifies the noun. A description that
  # only says "the library" is describing another product's just as well as
  # ours.
  test "every library tool names the brand in its description and title" do
    FactorinLibrary::ToolRegistry::LIBRARY.each do |tool|
      assert_includes tool.description, FactorinLibrary::Brand::NAME,
        "#{tool.tool_name}'s description does not say whose library it means"
      assert_includes tool.title.to_s, FactorinLibrary::Brand::NAME,
        "#{tool.tool_name}'s title does not say whose library it means"
    end
  end

  # The model's register. A model reading a description is the agent, and the
  # specs it learned from (MCP, Agent Skills) say agent, so what a tool tells
  # a model says "agent" and never "AI app".
  test "nothing a tool tells a model calls the host an AI app" do
    texts = FactorinLibrary::ToolRegistry.every.flat_map do |tool|
      [[tool.tool_name, tool.description], ["#{tool.tool_name} arguments", tool.input_schema_value.to_h.to_json]]
    end
    texts << ["ON_DEMAND_HINT", FactorinLibrary::LibraryAccess::ON_DEMAND_HINT]
    texts << ["PROSE_HINT", FactorinLibrary::MarkdownStyle::PROSE_HINT]

    texts.each do |where, text|
      refute_match(/\bAI apps?\b/i, text, "#{where} says \"AI app\" to a model; say \"agent\"")
    end
  end

  # Claude's directory listing reads the title from the annotations, not the
  # top-level field, and flags every tool that has it only there.
  test "every tool lists its title in its annotations too" do
    FactorinLibrary::ToolRegistry.every.each do |tool|
      listed = tool.to_h
      assert_equal listed[:title], listed.dig(:annotations, :title),
        "#{tool.tool_name} lists no annotations.title"
    end
  end

  # Descriptions point the model at sibling tools by name, and every host
  # serves the library's tools whole, so a library tool's description names
  # only library tools: a host that serves nothing else still has every tool
  # it is sent to.
  test "every tool a library tool's description names is a library tool" do
    known = FactorinLibrary::ToolRegistry::LIBRARY.map(&:tool_name).to_set

    FactorinLibrary::ToolRegistry::LIBRARY.each do |tool|
      tool.description.to_s.scan(/\b#{NAMESPACE}[a-z_]+\b/).each do |name|
        assert_includes known, name,
          "#{tool.tool_name}'s description sends the model to #{name}, which not every host serves"
      end
    end
  end

  test "no tool still answers to the pre-namespace name" do
    FactorinLibrary::ToolRegistry.every.each do |tool|
      refute tool.tool_name.start_with?("library_"),
        "#{tool.tool_name} kept the contested namespace"
    end
  end
end
