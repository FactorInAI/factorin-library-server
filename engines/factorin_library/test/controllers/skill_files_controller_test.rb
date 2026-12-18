# frozen_string_literal: true

require "test_helper"

class SkillFilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("skiller")
    @library = create_library!(name: "Skill files", owner: @admin)
    # The manifest names the skill after its folder, and nothing else names it.
    @skill_folder = create_skill!(library: @library, name: "test-skill", description: "A test skill",
      body: "# Test Skill Body", user: @admin)
    SkillFileManager.add_file!(skill_id: @skill_folder.id, directory: "references/",
      filename: "example.yml", body: "key: value\ntest: data", user: @admin)
    SkillFileManager.add_file!(skill_id: @skill_folder.id, directory: "scripts/",
      filename: "example.py", body: "print('Hello, world!')", user: @admin)
    @skill = Skill.facade_from(@skill_folder.reload)

    sign_in @admin
  end

  # ---- Show (read-only preview) ----

  test "should render SKILL.md directly at skill root" do
    get library_item_url(@library.slug, @skill.to_param)
    assert_response :success
  end

  test "should show SKILL.md file" do
    get library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md")
    assert_response :success
    assert_select "title", /test-skill/
    assert_match(/Test Skill Body/, @response.body)
  end

  test "should show nested YAML file with file preview" do
    get library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml")
    assert_response :success
    assert_select "title", /example\.yml/
    assert_match(/key: value/, @response.body)
  end

  test "should show nested Python file with file preview" do
    get library_item_url(@library.slug, "#{@skill.to_param}/scripts/example.py")
    assert_response :success
    assert_select "title", /scripts\/example\.py/
    assert_match(/Hello.*world/, @response.body)
  end

  # A path that names nothing is not found, wherever in the library it points.
  # There is no kind in the URL left to make a missing file inside a skill a
  # different kind of miss from any other.
  test "should return 404 for non-existent file" do
    get library_item_url(@library.slug, "#{@skill.to_param}/nonexistent.md")
    assert_response :not_found
  end

  test "should return 404 for non-existent skill" do
    get library_item_url(@library.slug, "nonexistent-skill/SKILL.md")
    assert_response :not_found
  end

  # ---- New ----

  test "should get new file form" do
    get library_item_url(@library.slug, @skill.to_param, mode: "new_file")
    assert_response :success
    assert_select "title", /New file/
  end

  test "should get new file form with directory preset" do
    get library_item_url(@library.slug, @skill.to_param, mode: "new_file", directory: "scripts/")
    assert_response :success
  end

  # ---- Create ----

  test "should create a new skill file" do
    post library_item_url(@library.slug, @skill.to_param, mode: "create_file"), params: {
      skill_file: {
        directory: "references/",
        filename: "new-ref.yml",
        body: "new: content"
      }
    }

    assert_navigates_to library_item_path(@library.slug, "#{@skill.to_param}/references/new-ref.yml")
    # Reload skill and check the file exists
    updated_skill = Skill.load(@skill.id)
    assert_equal "new: content", updated_skill.references["new-ref.yml"]
    # Original files should still be there
    assert_equal "key: value\ntest: data", updated_skill.references["example.yml"]
  end

  test "should reject invalid filename on create" do
    post library_item_url(@library.slug, @skill.to_param, mode: "create_file"), params: {
      skill_file: {
        directory: "references/",
        filename: "Bad Name.yml",
        body: "content"
      }
    }

    assert_response :redirect
    assert flash[:alert].present?
  end

  test "should reject duplicate filename on create" do
    post library_item_url(@library.slug, @skill.to_param, mode: "create_file"), params: {
      skill_file: {
        directory: "references/",
        filename: "example.yml",
        body: "duplicate"
      }
    }

    assert_response :redirect
    assert flash[:alert].present?
  end

  # ---- Edit ----

  test "should get edit form for existing file" do
    get library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml", mode: "edit")
    assert_response :success
    assert_select "title", /Edit example\.yml/
  end

  test "should 404 if file not found for edit" do
    get library_item_url(@library.slug, "#{@skill.to_param}/references/nonexistent.yml", mode: "edit")
    assert_response :not_found
  end

  # ---- Update ----

  test "should update file content" do
    patch library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml"), params: {
      skill_file: {
        directory: "references/",
        filename: "example.yml",
        original_path: "references/example.yml",
        body: "updated: content"
      }
    }

    assert_navigates_to library_item_path(@library.slug, "#{@skill.to_param}/references/example.yml")
    updated_skill = Skill.load(@skill.id)
    assert_equal "updated: content", updated_skill.references["example.yml"]
  end

  test "should rename file on update" do
    patch library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml"), params: {
      skill_file: {
        directory: "references/",
        filename: "renamed.yml",
        original_path: "references/example.yml",
        body: "key: value\ntest: data"
      }
    }

    assert_navigates_to library_item_path(@library.slug, "#{@skill.to_param}/references/renamed.yml")
    updated_skill = Skill.load(@skill.id)
    assert_nil updated_skill.references["example.yml"]
    assert_equal "key: value\ntest: data", updated_skill.references["renamed.yml"]
  end

  # A binary support file has no editor, so the form posts no body — and the
  # controller must not fill one in on its behalf. Reading the file back out
  # of object storage and passing it through as new content would make every
  # rename download the bytes, upload them again at a new key and leave a
  # version behind that was identical to the one before it.
  test "renaming a binary support file writes no version and no new object" do
    SkillFileManager.add_file!(skill_id: @skill.id, directory: "assets/",
      filename: "diagram.png", body: sample_png, user: @admin)
    item = SkillFileManager.find_file(skill_id: @skill.id, path: "assets/diagram.png")
    key = Attachment.facade_from(item).storage_key

    assert_no_difference -> { item.content_versions.count } do
      patch library_item_url(@library.slug, "#{@skill.to_param}/assets/diagram.png"), params: {
        skill_file: {directory: "assets/", filename: "chart.png",
                     original_path: "assets/diagram.png"}
      }
    end

    assert_navigates_to library_item_path(@library.slug, "#{@skill.to_param}/assets/chart.png")
    renamed = Attachment.facade_from(ContentItem.find(item.id))
    assert_equal "chart.png", renamed.name
    assert_equal key, renamed.storage_key
    assert_equal sample_png, renamed.body
  end

  # ── The manifest is a file, minus its bookkeeping ─────────────────────────
  #
  # SKILL.md reads and edits like any other file in the skill, except that its
  # frontmatter never appears in either. Those fields are set on the skill's own
  # page; showing them here too would be a second editor for the same values.

  test "the manifest's page shows its prose, not the block the app maintains" do
    get library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md")

    assert_response :success
    assert_match(/Test Skill Body/, @response.body)
    refute_match(/description: A test skill/, @response.body)
  end

  test "editing the manifest offers the prose and no way to move it" do
    get library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md", mode: "edit")

    assert_response :success
    assert_select "textarea#skill_file_body"
    assert_select "input[name=?]", "skill_file[directory]", {count: 0},
      "the manifest is what makes its folder a skill, and only at that path"
    assert_select "input[name=?]", "skill_file[filename]", {count: 0}
  end

  test "saving the manifest keeps the fields the skill's page owns" do
    patch library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md"), params: {
      skill_file: {original_path: "SKILL.md", body: "# Rewritten\n"}
    }

    reloaded = Skill.load(@skill.id)
    assert_equal "# Rewritten", reloaded.body.strip
    assert_equal "A test skill", reloaded.description, "the description is not the editor's to lose"
    assert_equal "test-skill", reloaded.frontmatter["name"]
  end

  # The manifest's frontmatter is not editable as text: a description typed
  # there and a description set on the skill's page would be two values for
  # one field.
  test "a description typed into the manifest's body does not become the skill's" do
    patch library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md"), params: {
      skill_file: {original_path: "SKILL.md",
                   body: "---\ndescription: Snuck in\n---\n\n# Body\n"}
    }

    assert_equal "A test skill", Skill.load(@skill.id).description
  end

  # ── Replacing a support file ──────────────────────────────────────────────
  #
  # A file with no text to type into is edited the way an attachment is: by
  # replacing it. The same drop zone, posting through the same save.

  def add_binary_support_file(name: "diagram.png", bytes: nil)
    SkillFileManager.add_file!(skill_id: @skill.id, directory: "assets/",
      filename: name, body: bytes || sample_png, user: @admin)
    SkillFileManager.find_file(skill_id: @skill.id, path: "assets/#{name}")
  end

  # An <img> needs a URL for its bytes, and this surface has no download
  # action of its own — without one the viewer would render src="" and fail on
  # "Nil location provided", for every image, PDF, audio file and video in
  # every skill. mode=download for an attachment-kind row crosses to
  # AttachmentsController, which holds the blob; the page itself stays here,
  # which is what the drop-zone and rename tests below are guarding. On a disk
  # the preview's bytes come from this host; a bucket redirects.
  test "a binary support file previews, and the preview URL serves its bytes" do
    with_disk_storage do
      add_binary_support_file

      get library_item_url(@library.slug, "#{@skill.to_param}/assets/diagram.png")

      assert_response :success
      src = nil
      assert_select "img[alt=?]", "diagram.png" do |images|
        src = images.first["src"]
      end
      assert src.present?, "the image preview must carry a src"

      get src
      assert_response :success
      assert_equal sample_png, response.body
    end
  end

  test "a text support file is offered no download URL it cannot serve" do
    get library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml")

    assert_response :success
    assert_select "a[href*='mode=download']", {count: 0},
      "there is no download action for a text file in a skill"
  end

  test "a binary support file is offered a drop zone rather than an editor" do
    add_binary_support_file

    get library_item_url(@library.slug, "#{@skill.to_param}/assets/diagram.png", mode: "edit")

    assert_response :success
    assert_select "textarea#skill_file_body", {count: 0},
      "an editor over bytes that are not text writes back whatever string it posts"
    assert_select "input[type=file][name=?]", "skill_file[file]"
  end

  test "dropping a file onto a support file replaces its bytes" do
    item = add_binary_support_file

    patch library_item_url(@library.slug, "#{@skill.to_param}/assets/diagram.png"), params: {
      skill_file: {directory: "assets/", filename: "diagram.png",
                   original_path: "assets/diagram.png",
                   file: Rack::Test::UploadedFile.new(
                     StringIO.new("replacement bytes"), "image/png", original_filename: "other.png"
                   )}
    }

    assert_equal "replacement bytes", Attachment.facade_from(ContentItem.find(item.id)).body
    assert_equal "diagram.png", ContentItem.find(item.id).name
  end

  # The reason the question is asked of the row and not of the filename: a
  # .zip previews as nothing at all, so a name-based guess would call it text
  # and hand it a code editor over its own bytes.
  test "a file that previews as nothing is still not text" do
    add_binary_support_file(name: "bundle.zip", bytes: "PK\x03\x04binary".b)

    get library_item_url(@library.slug, "#{@skill.to_param}/assets/bundle.zip", mode: "edit")

    assert_response :success
    assert_select "textarea#skill_file_body", {count: 0}
    assert_select "input[type=file][name=?]", "skill_file[file]"
  end

  test "a text support file past the inline threshold opens in the editor" do
    body = "<html>\n" + ("<p>A line of the page.</p>\n" * 400) + "</html>\n"
    SkillFileManager.add_file!(skill_id: @skill.id, directory: "assets/",
      filename: "page.html", body: body, user: @admin)
    item = SkillFileManager.find_file(skill_id: @skill.id, path: "assets/page.html")
    refute Attachment.facade_from(item).inline?, "over 8 KB, so its bytes live in storage"

    get library_item_url(@library.slug, "#{@skill.to_param}/assets/page.html", mode: "edit")

    assert_response :success
    assert_select "textarea#skill_file_body", text: /A line of the page/
  end

  test "should reject invalid filename on update" do
    patch library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml"), params: {
      skill_file: {
        directory: "references/",
        filename: "in valid.yml",
        original_path: "references/example.yml",
        body: "content"
      }
    }

    assert_response :redirect
    assert flash[:alert].present?
  end

  # ---- Delete ----

  test "should delete a file" do
    delete library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml")

    assert_navigates_to library_item_path(@library.slug, @skill.to_param)
    updated_skill = Skill.load(@skill.id)
    # references/ should be gone (was only file)
    assert_nil updated_skill.tree["references/"]&.dig("example.yml")
    # Other files should remain
    assert_not_nil updated_skill.scripts["example.py"]
    assert_not_nil updated_skill.tree["SKILL.md"]
  end

  test "should not delete SKILL.md" do
    delete library_item_url(@library.slug, "#{@skill.to_param}/SKILL.md")

    # Should redirect back with an error
    assert_response :redirect
    assert_match(/Cannot delete SKILL.md/, flash[:alert])
  end

  # A skill's support files are ordinary attachments, so an image belongs in
  # one exactly the way it belongs anywhere else.
  test "a binary support file uploads instead of being skipped" do
    file = Rack::Test::UploadedFile.new(StringIO.new(sample_png), "image/png",
      original_filename: "diagram.png")

    post library_item_path(@library.slug, @skill.to_param, mode: "upload_file"),
      params: {files: [file], directory: "assets/"}, headers: turbo_headers

    item = ContentItem.find_by(library: @library, name: "diagram.png")
    assert item, "the file should have been stored, not skipped"
    assert_equal "attachment", item.kind
    assert_equal sample_png, Attachment.facade_from(item).body
  end

  test "should preserve other files when deleting one" do
    # Add another file to references/
    SkillFileManager.add_file!(
      skill_id: @skill.id,
      directory: "references/",
      filename: "other.yml",
      body: "other: true",
      user: @admin
    )

    delete library_item_url(@library.slug, "#{@skill.to_param}/references/example.yml")

    assert_navigates_to library_item_path(@library.slug, @skill.to_param)
    updated_skill = Skill.load(@skill.id)
    assert_nil updated_skill.references["example.yml"]
    assert_equal "other: true", updated_skill.references["other.yml"]
  end
end
