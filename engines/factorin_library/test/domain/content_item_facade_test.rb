require "test_helper"

class ContentItemFacadeTest < ActiveSupport::TestCase
  test "frontmatter falls back to an empty hash when the YAML block is malformed" do
    library = create_library!(name: "Facade Library", owner: create_user!("owner"))
    note = Note.new(create_note!(library: library, name: "Task.md").item)
    note.instance_variable_set(:@payload, {"body" => "---\ntitle: [unclosed\nnested: {bad\n---\nBody."})

    result = nil
    assert_nothing_raised { result = note.frontmatter }
    assert_equal({}, result)
  end
end
