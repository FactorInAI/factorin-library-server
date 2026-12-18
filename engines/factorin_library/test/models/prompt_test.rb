require "test_helper"

# Prompt, a content item read as a prompt: its body and the schemas a caller
# fills and reads.
class PromptTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Prompts", owner: @user)
  end

  test "should load a prompt's name and body" do
    prompt = Prompt.load(create_prompt!(library: @library, name: "Test Prompt One.md",
      body: "Test prompt one content", user: @user).id)

    assert_equal "Test Prompt One.md", prompt.name
    assert_equal "Test prompt one content\n", prompt.body
  end

  test "should create library-level prompt through service" do
    prompt = nil
    assert_difference -> { ContentItem.where(library: @library, kind: "prompt").count }, 1 do
      prompt = create_prompt!(library: @library, name: "New Library Prompt.md", body: "Test body", user: @user)
    end

    assert_equal "New Library Prompt.md", prompt.name
    assert_equal "Test body\n", prompt.body
    assert_equal @library, prompt.library
  end

  test "should parse schemas correctly" do
    input_schema = {
      "type" => "object",
      "properties" => {"query" => {"type" => "string", "description" => "Search query"}},
      "required" => ["query"]
    }
    output_schema = {
      "type" => "object",
      "properties" => {"results" => {"type" => "array", "description" => "Search results"}}
    }
    created = create_prompt!(library: @library, name: "Prompt with Schemas.md", body: "Test content with schemas",
      user: @user, input_schema: input_schema, output_schema: output_schema)
    prompt = Prompt.load(created.id)

    assert_kind_of Hash, prompt.input_schema
    assert_equal "object", prompt.input_schema["type"]
    assert_includes prompt.input_schema["properties"].keys, "query"

    assert_kind_of Hash, prompt.output_schema
    assert_equal "object", prompt.output_schema["type"]
    assert_includes prompt.output_schema["properties"].keys, "results"
  end

  test "should expose underlying content item" do
    prompt = create_prompt!(library: @library, user: @user)
    assert_kind_of ContentItem, prompt.item
    assert_equal "prompt", prompt.item.kind
  end
end
