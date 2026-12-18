# frozen_string_literal: true

require "test_helper"

# The web editor against a file that changed while it was open: the form
# posts the version it was opened on, a save over a newer one writes nothing
# and comes back with what was typed and who changed the file, and "Keep
# both" saves what was typed beside it. Nothing here writes over the newer
# version.
class StaleSavesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("editor-admin")
    @library = create_library!(name: "Stale saves", owner: @admin)
    @folder = create_folder!(library: @library, name: "Plans")
    @note = create_note!(library: @library, folder: @folder, name: "Tides.md", body: "The harbor fills at dawn.", user: @admin).item
    sign_in @admin
  end

  def note_page(**params) = library_item_path(@library.slug, @note.reload.path, **params)

  # An agent's write, after the edit page was opened: version 2.
  def agent_writes(item = @note, body: "The harbor fills at dusk.")
    ContentVersionImporter.call(content_item: item, payload: item.current_payload.merge("body" => body),
      user: @admin, source: "mcp")
  end

  def current = @note.reload.current_version

  # What the notice calls the person, and what their copy is marked with: a
  # host whose logins carry no name marks it "copy" alone.
  def admin_name = PersonNameHelper.of(@admin)

  def copy_label(count = nil)
    [@admin.name.present? ? "#{@admin.name}'s copy" : "copy", count].compact.join(" ")
  end

  test "the edit form carries the version it was opened on" do
    get note_page(mode: "edit")

    assert_response :success
    assert_select "input[type=hidden][name=?][value=?]", "note[base_version]", "1"
  end

  test "a save on the version the form was opened on is written" do
    patch note_page, params: {note: {name: "Tides", body: "Mine.", base_version: 1}}

    assert_equal ["Mine.\n", 2], [current.payload["body"], current.version_number]
  end

  test "a save over a newer version writes nothing and says who changed the file" do
    agent_writes

    assert_no_difference -> { ContentVersion.where(content_item_id: @note.id).count } do
      patch note_page, params: {note: {name: "Tides", body: "The harbor fills at noon.", base_version: 1}}
    end

    assert_response :conflict
    assert_equal "The harbor fills at dusk.\n", current.payload["body"]
    assert_select "[role=alert]", text: /Changed while you were editing/
    assert_select "[role=alert]", text: /#{Regexp.escape(admin_name)} saved version 2 through MCP\./
    assert_select "[role=alert]", text: /Your edits are not saved/
    # What the person typed is still in the editor, on the version they opened.
    assert_select "textarea[name=?]", "note[body]", text: /The harbor fills at noon\./
    assert_select "input[type=hidden][name=?][value=?]", "note[base_version]", "1"
  end

  test "the refusal offers what changed since the version the form opened on, and to keep both" do
    agent_writes
    agent_writes(body: "The harbor fills at midnight.")

    patch note_page, params: {note: {name: "Tides", body: "Mine.", base_version: 1}}

    changes = library_diff_content_item_version_path(library_slug: @library.slug, content_item_id: @note.id,
      version_number: 3, since: 1)
    assert_select "button[data-resource-viewer-diff-url-param=?]", changes, text: /View changes/
    assert_select "button[type=submit][form=content_item_form][name=?][value=?]", "note[keep_both]", "1", text: /Keep both/

    get changes
    diff = JSON.parse(response.body)["diff"]
    assert_includes diff, "-The harbor fills at dawn."
    assert_includes diff, "+The harbor fills at midnight."
  end

  test "saving again from the refusal is refused again, never written over" do
    agent_writes

    2.times do
      patch note_page, params: {note: {name: "Tides", body: "Mine.", base_version: 1}}
      assert_response :conflict
    end
    assert_equal 2, current.version_number
  end

  test "keep both saves what was typed as a new note beside the one that changed" do
    agent_writes

    assert_difference -> { @library.content_items.active.count }, 1 do
      patch note_page, params: {note: {name: "Tides", body: "The harbor fills at noon.", base_version: 1, keep_both: 1}}
    end

    copy = @library.content_items.active.find_by!(name: "Tides (#{copy_label}).md")
    assert_equal [@folder.id, "note", "The harbor fills at noon.\n"], [copy.folder_id, copy.kind, copy.current_payload["body"]]
    assert_equal ["The harbor fills at dusk.\n", 2], [current.payload["body"], current.version_number]
    assert_navigates_to library_item_path(@library.slug, copy.path)
  end

  test "a second copy takes the next free name" do
    agent_writes
    2.times { patch note_page, params: {note: {name: "Tides", body: "Mine.", base_version: 1, keep_both: 1}} }

    assert @library.content_items.active.exists?(name: "Tides (#{copy_label(2)}).md")
  end

  test "a prompt's save over a newer version is refused, and keep both copies its schemas" do
    schema = {"type" => "object", "properties" => {"port" => {"type" => "string"}}}
    prompt = create_prompt!(library: @library, name: "Summarize.md", body: "Summarize.", user: @admin, input_schema: schema).item
    agent_writes(prompt, body: "Summarize the tides.")
    page = library_item_path(@library.slug, prompt.path)

    patch page, params: {prompt: {name: "Summarize", body: "Mine.", base_version: 1}}

    assert_response :conflict
    assert_equal "Summarize the tides.\n", prompt.reload.current_payload["body"]
    assert_select "button[type=submit][name=?]", "prompt[keep_both]"

    patch page, params: {prompt: {name: "Summarize", body: "Mine.", base_version: 1, keep_both: 1}}

    copy = @library.content_items.active.find_by!(name: "Summarize (#{copy_label}).md")
    assert_equal ["prompt", "Mine.\n", schema], [copy.kind, copy.current_payload["body"], copy.current_payload["input_schema"]]
    assert_equal 2, prompt.reload.current_version.version_number
  end

  test "a text attachment's save over a newer version comes back with the text and keeps both" do
    attachment = create_attachment!(library: @library, name: "tides.csv", bytes: "hour,height\n", content_type: "text/csv", user: @admin).item
    AttachmentManager.update!(item_id: attachment.id, user: @admin, io: StringIO.new("hour,height\n6,2.1\n"),
      byte_size: 18, content_type: "text/csv", source: "mcp")
    page = library_item_path(@library.slug, attachment.path)

    patch page, params: {attachment: {name: "tides.csv", body: "hour,height\n7,3.0\n", base_version: 1}}

    assert_response :conflict
    assert_equal 2, attachment.reload.current_version.version_number
    assert_select "[role=alert]", text: /Changed while you were editing/
    assert_select "textarea[name=?]", "attachment[body]", text: /7,3\.0/

    patch page, params: {attachment: {name: "tides.csv", body: "hour,height\n7,3.0\n", base_version: 1, keep_both: 1}}

    copy = @library.content_items.active.find_by!(name: "tides (#{copy_label}).csv")
    assert_equal "hour,height\n7,3.0\n", copy.to_facade.text
    assert_equal 2, attachment.reload.current_version.version_number
  end

  test "a skill file's save over a newer version is refused, and keep both saves a file beside it" do
    skill = create_skill!(library: @library, name: "tide-tables", user: @admin)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.yml", body: "high: 6", user: @admin)
    file = SkillFileManager.find_file(skill_id: skill.id, path: "references/table.yml")
    page = library_item_path(@library.slug, "#{skill.path}/references/table.yml")

    get library_item_path(@library.slug, "#{skill.path}/references/table.yml", mode: "edit")
    assert_select "input[type=hidden][name=?][value=?]", "skill_file[base_version]", "1"

    SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/table.yml", directory: "references/",
      filename: "table.yml", body: "high: 7", user: @admin, source: "mcp")
    posted = {directory: "references/", filename: "table.yml", original_path: "references/table.yml", body: "high: 8", base_version: 1}

    patch page, params: {skill_file: posted}

    assert_response :conflict
    assert_equal 2, file.reload.current_version.version_number
    assert_select "[role=alert]", text: /Changed while you were editing/
    assert_select "button[type=submit][name=?]", "skill_file[keep_both]"

    patch page, params: {skill_file: posted.merge(keep_both: 1)}

    copy = SkillFileManager.find_file(skill_id: skill.id, path: "references/table-copy.yml")
    assert_equal "high: 8", copy.to_facade.text
    assert_equal 2, file.reload.current_version.version_number
  end

  # A form is addressed by its file's path, which another file can take.
  test "a save is not written to another file that took the address after the form was opened" do
    get note_page(mode: "edit")
    assert_select "input[type=hidden][name=?][value=?]", "note[base_item_id]", @note.id.to_s
    page = note_page
    NoteManager.move_to_folder!(item_id: @note.id, folder: nil, user: @admin)
    newcomer = create_note!(library: @library, folder: @folder, name: "Tides.md", body: "Another file.", user: @admin).item

    patch page, params: {note: {name: "Tides", body: "Mine.", base_version: 1, base_item_id: @note.id}}

    assert_response :conflict
    assert_equal ["Another file.\n", 1], [newcomer.reload.current_payload["body"], newcomer.current_version.version_number]
    assert_equal 1, current.version_number
    assert_select "[role=alert]", text: /another file is at this address now/
    assert_select "[role=alert] button", text: /View changes/, count: 0

    patch page, params: {note: {name: "Tides", body: "Mine.", base_version: 1, base_item_id: @note.id, keep_both: 1}}

    copy = @library.content_items.active.find_by!(name: "Tides (#{copy_label}).md")
    assert_equal "Mine.\n", copy.current_payload["body"]
    assert_equal 1, newcomer.reload.current_version.version_number
  end

  test "a prompt's refused save comes back with the skills its form chose" do
    create_skill!(library: @library, name: "tide-tables", user: @admin)
    chosen = create_skill!(library: @library, name: "moon-phases", user: @admin)
    prompt = create_requiring_prompt!(library: @library, name: "Forecast.md", user: @admin, skills: ["tide-tables/SKILL.md"]).item
    agent_writes(prompt, body: "Forecast the tides.")

    patch library_item_path(@library.slug, prompt.path),
      params: {prompt: {name: "Forecast", body: "Mine.", base_version: 1, skill_requirement_ids: [chosen.id].to_json}}

    assert_response :conflict
    # The form's own picker: a host may draw the prompt's skills elsewhere on the page.
    assert_select "input[type=hidden][name=?][value=?]", "prompt[skill_requirement_ids]", [chosen.id].to_json
  end

  # The newer version's bytes are in the store, and the store is not
  # answering, in a way no adapter translates (a dropped connection): the
  # draft still comes back, since the page fetches none of them.
  test "a text attachment's stale save comes back with the text without reading the newer bytes" do
    attachment = create_attachment!(library: @library, name: "tides.csv", bytes: "hour,height\n", content_type: "text/csv", user: @admin).item
    stored = "hour,height\n" + ("6,2.1\n" * (AttachmentManager.inline_threshold_size / 6 + 1))
    AttachmentManager.update!(item_id: attachment.id, user: @admin, io: StringIO.new(stored),
      byte_size: stored.bytesize, content_type: "text/csv", source: "mcp")
    refute attachment.reload.to_facade.inline?, "the newer version was expected to be in the store"
    unavailable = ->(key:) { raise IOError, "No connection to read #{key}" }

    FactorinLibrary.storage.stub(:get, unavailable) do
      patch library_item_path(@library.slug, attachment.path),
        params: {attachment: {name: "tides.csv", body: "hour,height\n7,3.0\n", base_version: 1}}
    end

    assert_response :conflict
    assert_select "[role=alert]", text: /Changed while you were editing/
    assert_select "textarea[name=?]", "attachment[body]", text: /7,3\.0/
  end

  test "a text attachment replaced with bytes that are not text still comes back in the editor" do
    attachment = create_attachment!(library: @library, name: "tides.csv", bytes: "hour,height\n", content_type: "text/csv", user: @admin).item
    AttachmentManager.update!(item_id: attachment.id, user: @admin, io: StringIO.new(sample_png),
      byte_size: sample_png.bytesize, content_type: "image/png", source: "mcp")
    page = library_item_path(@library.slug, attachment.path)

    patch page, params: {attachment: {name: "tides.csv", body: "hour,height\n7,3.0\n", base_version: 1}}

    assert_response :conflict
    assert_select "textarea[name=?]", "attachment[body]", text: /7,3\.0/

    patch page, params: {attachment: {name: "tides.csv", body: "hour,height\n7,3.0\n", base_version: 1, keep_both: 1}}

    copy = @library.content_items.active.find_by!(name: "tides (#{copy_label}).csv").to_facade
    assert_equal ["text/csv", "hour,height\n7,3.0\n"], [copy.content_type, copy.text]
  end

  test "a skill's text file replaced with bytes that are not text still comes back in the editor" do
    skill = create_skill!(library: @library, name: "tide-tables", user: @admin)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.csv", body: "hour,height\n", user: @admin)
    SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/table.csv", directory: "references/",
      filename: "table.csv", body: sample_png, content_type: "image/png", user: @admin, source: "mcp")
    page = library_item_path(@library.slug, "#{skill.path}/references/table.csv")
    posted = {directory: "references/", filename: "table.csv", original_path: "references/table.csv", body: "hour,height\n7,3.0\n", base_version: 1}

    patch page, params: {skill_file: posted}

    assert_response :conflict
    assert_select "textarea[name=?]", "skill_file[body]", text: /7,3\.0/

    patch page, params: {skill_file: posted.merge(keep_both: 1)}

    copy = SkillFileManager.find_file(skill_id: skill.id, path: "references/table-copy.csv")
    assert_equal "hour,height\n7,3.0\n", copy.to_facade.text
  end

  # The service is told which file the form opened, and holds the save to it:
  # the path is resolved again there, after the controller's own look.
  test "a skill file's save names the file its form opened" do
    skill = create_skill!(library: @library, name: "tide-tables", user: @admin)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.yml", body: "high: 6", user: @admin)
    file = SkillFileManager.find_file(skill_id: skill.id, path: "references/table.yml")
    passed = nil
    recording = lambda do |**arguments|
      passed = arguments
      Skill.facade_from(skill)
    end

    SkillFileManager.stub(:update_file!, recording) do
      patch library_item_path(@library.slug, "#{skill.path}/references/table.yml"), params: {skill_file: {
        directory: "references/", filename: "table.yml", original_path: "references/table.yml", body: "high: 8",
        base_version: 1, base_item_id: file.id
      }}
    end

    assert_equal ["1", file.id.to_s], [passed[:base_version].to_s, passed[:base_item_id].to_s]
  end

  test "changes that cannot be read from storage are answered in a line, not an error" do
    changes = library_diff_content_item_version_path(library_slug: @library.slug, content_item_id: @note.id,
      version_number: 2, since: 1)
    agent_writes
    unreadable = ->(**) { raise FactorinLibrary::Storage::DownloadError, "Nothing stored at k" }

    ContentVersionDiffBuilder.stub(:call, unreadable) { get changes }

    assert_response :success
    assert_nil response.parsed_body["diff"]
    assert_match(/could not be read/, response.parsed_body["unavailable"])
  end

  test "a skill's manifest saved over a newer version is refused" do
    skill = create_skill!(library: @library, name: "tide-tables", body: "Read the table.", user: @admin)
    manifest = skill.content_items.find_by!(name: SkillMd::FILENAME)
    SkillManager.update!(skill_id: skill.id, body: "Read the table twice.", user: @admin, source: "mcp")

    patch library_item_path(@library.slug, "#{skill.path}/SKILL.md"), params: {
      skill_file: {directory: "", filename: "SKILL.md", original_path: "SKILL.md", body: "Mine.", base_version: 1}
    }

    assert_response :conflict
    assert_equal 2, manifest.reload.current_version.version_number
    assert_includes manifest.current_payload["body"], "Read the table twice."
  end
end
