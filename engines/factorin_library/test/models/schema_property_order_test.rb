require "test_helper"

# A prompt's inputs and outputs are shown in the order they were written, and
# that order is the order of the keys of its schemas' `properties`. jsonb sorts
# an object's keys (by length, then bytewise), so every column a schema is
# kept in is json, which returns them in the order they were stored.
class SchemaPropertyOrderTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Schemas", owner: @user)
    @item = create_prompt!(library: @library, name: "Test Prompt One.md", user: @user).item
  end

  # Deliberately in neither alphabetical nor jsonb (length-first) order.
  ORDER = %w[topic audience tone a_very_long_property_name b].freeze

  def schema(names = ORDER)
    {
      "type" => "object",
      "properties" => names.to_h { |name| [name, {"type" => "string", "description" => "The #{name}"}] },
      "required" => []
    }
  end

  def prompt_payload(input_names = ORDER, output_names = ORDER.reverse)
    {
      "body" => "Write about it",
      "input_schema" => schema(input_names),
      "output_schema" => schema(output_names)
    }
  end

  def write(item, payload)
    ContentVersion.coalesce_or_create!(
      item: item, payload: payload, schema_version: PromptSchemaV1::VERSION,
      source: "editor", user: @user
    )
  end

  test "the premise: Postgres json keeps key order and jsonb does not" do
    connection = ActiveRecord::Base.connection
    text = '{"topic": 1, "audience": 2, "b": 3}'

    keys = ->(type) {
      value = connection.select_value("SELECT #{connection.quote(text)}::#{type}")
      (value.is_a?(String) ? JSON.parse(value) : value).keys
    }

    assert_equal %w[topic audience b], keys.call("json")
    assert_equal %w[b topic audience], keys.call("jsonb")
  end

  test "the column that holds a prompt's schemas is json" do
    assert_equal :json, ContentVersion.columns_hash["payload"].type
  end

  test "a prompt version's schemas come back in the order they were written" do
    item = @item
    version = write(item, prompt_payload)

    reloaded = ContentVersion.find(version.id)
    assert_equal ORDER, reloaded.payload["input_schema"]["properties"].keys
    assert_equal ORDER.reverse, reloaded.payload["output_schema"]["properties"].keys

    prompt = Prompt.new(ContentItem.find(item.id))
    assert_equal ORDER, prompt.input_schema["properties"].keys
    assert_equal ORDER.reverse, prompt.output_schema["properties"].keys
  end

  test "the order is read back the same through the content item's current version" do
    item = @item
    write(item, prompt_payload)

    assert_equal ORDER, ContentItem.find(item.id).current_version.payload.dig("input_schema", "properties").keys
  end

  test "reordering a schema's properties changes the checksum" do
    original = ContentVersion.calculate_checksum(prompt_payload)
    reordered = ContentVersion.calculate_checksum(prompt_payload(ORDER.rotate))

    assert_not_equal original, reordered
  end

  test "reordering a nested object's properties changes the checksum" do
    nested = ->(names) {
      {"output_schema" => {"type" => "object", "properties" => {
        "rows" => {"type" => "array", "items" => {"type" => "object", "properties" => names.to_h { |name| [name, {"type" => "string"}] }}}
      }}}
    }

    assert_not_equal ContentVersion.calculate_checksum(nested.call(ORDER)), ContentVersion.calculate_checksum(nested.call(ORDER.rotate))
  end

  test "the checksum still ignores the order of every other key" do
    payload = prompt_payload
    shuffled = payload.to_a.reverse.to_h
    shuffled["input_schema"] = shuffled["input_schema"].to_a.reverse.to_h
    shuffled["input_schema"]["properties"] = shuffled["input_schema"]["properties"].transform_values { |property| property.to_a.reverse.to_h }

    assert_equal ContentVersion.calculate_checksum(payload), ContentVersion.calculate_checksum(shuffled)
  end

  test "a payload with no schemas sums as it always has" do
    payload = {"body" => "Note body", "user_frontmatter" => {"b" => 1, "a" => 2}}
    sorted = {"body" => "Note body", "user_frontmatter" => {"a" => 2, "b" => 1}}

    assert_equal Digest::SHA256.hexdigest(sorted.to_json), ContentVersion.calculate_checksum(payload)
  end

  test "saving a reordered schema is an edit, not a no-op" do
    item = @item
    write(item, prompt_payload)
    before = item.reload.current_version.checksum

    write(item, prompt_payload(ORDER.rotate))

    current = item.reload.current_version
    assert_not_equal before, current.checksum
    assert_equal ORDER.rotate, ContentVersion.find(current.id).payload["input_schema"]["properties"].keys
  end

  test "saving the same schema in the same order is still a no-op" do
    item = @item
    first = write(item, prompt_payload)

    assert_no_difference -> { item.content_versions.count } do
      assert_equal first.id, write(item, prompt_payload).id
    end
  end

  test "the prompt form's saved schema keeps the order it was submitted in" do
    item = @item
    submitted = schema(ORDER.reverse).to_json

    PromptManager.update!(item_id: item.id, user: @user, body: "Write about it",
      input_schema: JSON.parse(submitted))

    assert_equal ORDER.reverse, Prompt.new(ContentItem.find(item.id)).input_schema["properties"].keys
  end
end
