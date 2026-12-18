# frozen_string_literal: true

require "test_helper"

class ContentVersionImporterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Importing", owner: @user)
    @note = create_note!(library: @library, name: "Imported Doc.md", body: "v1 body", user: @user)
    @item = @note.item
  end

  test "appends a new version for a changed note payload" do
    version = ContentVersionImporter.call(
      content_item: @item,
      payload: {"body" => "changed"},
      user: @user
    )

    assert_equal 2, version.version_number
    # ContentVersion normalizes a note body to end in exactly one newline,
    # so what is stored is the file a GET would serve.
    assert_equal "changed\n", @item.reload.current_payload["body"]
  end

  test "returns the current version unchanged when the payload is identical" do
    current = @item.current_version

    version = nil
    assert_no_difference "@item.content_versions.count" do
      version = ContentVersionImporter.call(
        content_item: @item,
        payload: current.payload,
        user: @user
      )
    end

    assert_equal current.id, version.id
  end

  test "raises ImportError when the payload fails schema validation" do
    error = assert_raises(ContentVersionImporter::ImportError) do
      ContentVersionImporter.call(
        content_item: @item,
        payload: "not a hash",
        user: @user
      )
    end

    assert_match(/Payload validation failed/, error.message)
  end

  test "refuses a SKILL.md whose frontmatter will not parse, saying how to fix it" do
    skill = SkillManager.create!(library: @library, name: "Pull Quote", description: "d", body: "b", user: @user)
    manifest = skill.skill_md_item

    error = assert_raises(ContentVersionImporter::ImportError) do
      ContentVersionImporter.call(content_item: manifest, payload: {"body" => "---\nname: pull-quote\ndescription: 'Render a pull-quote image: quote over a plate, with\n  the headshot. Optional --style tweet renders Jon's card instead.'\n---\n# Pull quote\n\nTurns a quote into an image.\n"}, user: @user)
    end

    assert_match(/Invalid YAML frontmatter.*Nothing was saved/m, error.message)
    assert_equal 1, manifest.content_versions.count
  end

  test "a note named SKILL.md outside a skill is not a manifest and is written as it is" do
    note = create_note!(library: @library, name: "SKILL.md", body: "x", user: @user)

    version = ContentVersionImporter.call(content_item: note.item, payload: {"body" => "---\nname: pull-quote\ndescription: 'Render a pull-quote image: quote over a plate, with\n  the headshot. Optional --style tweet renders Jon's card instead.'\n---\n# Pull quote\n\nTurns a quote into an image.\n"}, user: @user)

    assert_equal 2, version.version_number
  end

  test "a write announces the item changed" do
    items = []
    subscriber = ->(*, payload) { items << payload[:content_item] }

    ActiveSupport::Notifications.subscribed(subscriber, "library.item_changed") do
      ContentVersionImporter.call(content_item: @item, payload: {"body" => "changed"}, user: @user)
    end

    assert_equal [@item.id], items.map(&:id)
  end

  test "a viewer's write is refused and saves nothing" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")

    assert_no_difference "@item.content_versions.count" do
      assert_raises(SecurityError) do
        ContentVersionImporter.call(content_item: @item, payload: {"body" => "changed"}, user: viewer)
      end
    end
  end
  test "a write to a file archived since the caller read it is refused and saves nothing" do
    read = ContentItem.find(@item.id)
    base = @item.current_version.version_number
    NoteManager.archive!(item_id: @item.id, user: @user)

    assert_no_difference "@item.content_versions.count" do
      error = assert_raises(ContentVersionImporter::ImportError) do
        ContentVersionImporter.call(content_item: read, payload: {"body" => "changed"}, user: @user, base_version: base)
      end
      assert_match(/has been removed/, error.message)
    end
  end
end
