# frozen_string_literal: true

require "test_helper"

class ContentItemConverterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Converting", owner: @user)
    @open = create_folder!(library: @library, name: "open")
  end

  test "a note becomes a prompt without touching its payload or its place" do
    note = create_note!(library: @library, user: @user, name: "Idea.md", body: "Some body", folder: @open)
    item = note.item

    facade = ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt")

    assert_instance_of Prompt, facade
    assert_equal "prompt", item.reload.kind
    assert_equal "Idea.md", item.name
    assert_equal @open.id, item.folder_id
    assert_equal "Some body\n", item.current_payload["body"]
    assert_equal 1, item.content_versions.count, "converting writes no new version"
  end

  test "the old index row goes and the new one arrives, so the tree shows one node" do
    note = create_note!(library: @library, user: @user, name: "Swap.md", body: "x")
    item = note.item
    assert NoteIndex.find_by(content_item_id: item.id)

    ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt")

    assert_nil NoteIndex.find_by(content_item_id: item.id)
    index = PromptIndex.find_by(content_item_id: item.id)
    assert index
    assert_equal "Swap.md", index.name
  end

  test "note to prompt and back leaves the row where it started" do
    note = create_note!(library: @library, user: @user, name: "Round.md", body: "body")
    item = note.item

    ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt")
    ContentItemConverter.convert!(item_id: item.id, to_kind: "note")

    assert_equal "note", item.reload.kind
    assert NoteIndex.find_by(content_item_id: item.id)
    assert_nil PromptIndex.find_by(content_item_id: item.id)
    assert_equal "body\n", item.current_payload["body"]
  end

  test "converting to the kind it already is does nothing" do
    item = create_note!(library: @library, user: @user).item

    facade = ContentItemConverter.convert!(item_id: item.id, to_kind: "note")

    assert_instance_of Note, facade
    assert_equal "note", item.reload.kind
  end

  test "an attachment has no counterpart to convert to" do
    item = create_note!(library: @library, user: @user).item
    item.update_column(:kind, "attachment")

    assert_empty ContentItemConverter.target_kinds_for(item)
    assert_raises(ContentItemConverter::NotConvertibleError) do
      ContentItemConverter.convert!(item_id: item.id, to_kind: "note")
    end
  end

  test "target_kinds_for offers the counterpart and only the counterpart" do
    assert_equal ["prompt"], ContentItemConverter.target_kinds_for(create_note!(library: @library, user: @user).item)
    assert_equal ["note"], ContentItemConverter.target_kinds_for(create_prompt!(library: @library, user: @user).item)
    assert_empty ContentItemConverter.target_kinds_for(nil)
  end

  # The item moves from one index table to another, which is the tree's shape.
  test "converting announces the tree changed" do
    item = create_note!(library: @library, user: @user).item
    libraries = []
    subscriber = ->(*, payload) { libraries << payload[:library] }

    ActiveSupport::Notifications.subscribed(subscriber, "library.tree_changed") do
      ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt", user: @user)
    end

    assert_equal [@library.id], libraries.map(&:id)
  end

  test "a viewer cannot convert" do
    item = create_note!(library: @library, user: @user).item
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")

    assert_raises(SecurityError) { ContentItemConverter.convert!(item_id: item.id, to_kind: "prompt", user: viewer) }
    assert_equal "note", item.reload.kind
  end
end
