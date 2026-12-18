require "test_helper"

# A copy of a note, prompt, attachment or skill in another library. What a
# host carries onto a copy besides (ContentItemCopier#copy_host_additions),
# and the integrations a host resolves, are each host's own to test.
class ContentItemCopierTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @destination = create_library!(name: "Copy destination", owner: @user)
    @author = create_user!("author")
    @origin_library = create_library!(name: "Copy origin", owner: @author)
  end

  test "copies a prompt, recording where it came from" do
    prompt = create_prompt!(library: @origin_library, name: "Setup library.md", body: "Set it up.", user: @author)

    copy = ContentItemCopier.call(origin: prompt, destination_library: @destination, user: @user)

    assert_equal "Setup library.md", copy.name
    assert_equal @destination.id, copy.content_item.library_id
    assert_equal "Set it up.", copy.payload["body"].strip
    version = copy.content_item.current_version
    assert_equal "copy_sync", version.source
    assert_equal prompt.content_item.id, version.origin_content_item_id
    assert_equal prompt.content_item.current_version.id, version.origin_content_version_id
    assert_equal @user, version.user
  end

  # The role is asked where the copy lands, of the person it is for.
  test "a viewer of the destination copies nothing into it" do
    prompt = create_prompt!(library: @origin_library, name: "Setup library.md", user: @author)
    viewer = create_user!("viewer")
    add_member!(@destination, viewer, role: "viewer")

    assert_raises(SecurityError) do
      ContentItemCopier.call(origin: prompt, destination_library: @destination, user: viewer)
    end
    assert_empty @destination.content_items.where(name: "Setup library.md")
  end

  test "copies a skill, preserving its name" do
    origin = make_skill("tdd")

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user
    )

    # The name survives the copy unchanged, and the SKILL.md name still
    # matches it, so the first local edit produces no reformatting diff.
    assert_equal "tdd", copy.name
    assert_includes copy.tree["SKILL.md"], "name: tdd"
    assert_equal origin.skill_md_item.id, copy.skill_md_item.current_version.origin_content_item_id
  end

  test "increments the copied skill's name on collision in the destination library" do
    origin = make_skill("helper")
    # Pre-existing skill in the destination already occupies the "helper" name.
    create_skill!(library: @destination, name: "helper", user: @user)

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user
    )

    assert_equal "helper-2", copy.name
  end

  test "copies a prompt's required skills and points its paths at the copies" do
    skill = make_skill("formatter", integrations: [integration_reference])
    prompts = create_folder!(library: @origin_library, name: "Prompts")
    prompt = make_prompt("Summarize.md", folder: prompts, skills: ["../formatter/SKILL.md"])

    copy = ContentItemCopier.call(
      origin: prompt, destination_library: @destination, user: @user
    )
    copy_item = copy.content_item

    # The required skill is copied into the destination library too, and the
    # copy's path is rewritten from where the copy sits.
    copied_skill_folder = copy_item.required_skills.first
    assert_equal 1, copy_item.required_skills.count
    refute_equal skill.folder.id, copied_skill_folder.id
    assert_equal @destination, copied_skill_folder.library
    assert_equal ["formatter/SKILL.md"], declared_paths(copy_item)
    assert_equal skill.skill_md_item.id,
      Skill.facade_from(copied_skill_folder).skill_md_item.current_version.origin_content_item_id

    # ...its own declaration with it, as its SKILL.md wrote it.
    assert_equal skill.frontmatter["metadata"], Skill.facade_from(copied_skill_folder).frontmatter["metadata"]

    # Origin's requirement still points at the origin skill.
    assert_equal [skill.folder.id], prompt.content_item.reload.required_skills.map(&:id)
  end

  test "a copied skill keeps its support files and directories" do
    origin = make_skill("deploy")
    SkillFileManager.add_file!(skill_id: origin.folder.id, directory: "scripts/", filename: "run.sh", body: "echo\n", user: @author)

    copy = ContentItemCopier.call(origin: origin, destination_library: @destination, user: @user)

    assert_equal "echo\n", SkillFileManager.find_file(skill_id: copy.folder.id, path: "scripts/run.sh").to_facade.body
  end

  test "an integration reference is copied as the file wrote it, known here or not" do
    unknown = {"mcp" => "https://mcp.example.com/sse"}
    prompt = make_prompt("Uses Mail.md", integrations: [integration_reference, unknown])

    copy = ContentItemCopier.call(origin: prompt, destination_library: @destination, user: @user)

    assert_equal Prompt.facade_from(prompt.content_item).payload["user_frontmatter"],
      Prompt.facade_from(copy.content_item).payload["user_frontmatter"]
    assert_equal [integration_reference, unknown],
      RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(copy.content_item)).integrations
  end

  test "reuses an existing destination copy of a required skill instead of duplicating it" do
    skill = make_skill("helper")
    existing_copy = ContentItemCopier.call(
      origin: skill, destination_library: @destination, user: @user
    )
    existing_copy.folder.update!(name: "helper-copy")

    prompt = make_prompt("Uses Helper.md", skills: ["helper/SKILL.md"])

    copy = assert_no_difference -> { Folder.skills.where(library: @destination).count } do
      ContentItemCopier.call(origin: prompt, destination_library: @destination, user: @user)
    end

    assert_equal [existing_copy.folder.id], copy.content_item.required_skills.map(&:id)
    assert_equal ["helper-copy/SKILL.md"], declared_paths(copy.content_item)
  end

  test "an invalid declaration is copied byte for byte" do
    prompt = make_prompt("Odd.md", declaration: "{\"version\": 9}")

    copy = ContentItemCopier.call(origin: prompt, destination_library: @destination, user: @user)

    assert_equal "{\"version\": 9}", Prompt.facade_from(copy.content_item).payload.dig("user_frontmatter", "metadata", RequirementsDeclaration::KEY)
    assert_equal :invalid, RequirementsProjector.read(copy.content_item).status
  end

  # --- destination_folder -------------------------------------------------------

  test "files the copy under the requested destination folder" do
    origin = make_skill("tdd")
    design = create_folder!(library: @destination, name: "design")

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user,
      destination_folder: design
    )

    assert_equal "design/tdd", copy.path
  end

  test "a nil destination folder keeps the copy at the library root" do
    origin = make_skill("rooted")

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user,
      destination_folder: nil
    )

    assert_equal "rooted", copy.path
  end

  test "increments inside the destination folder on collision" do
    origin = make_skill("helper")
    design = create_folder!(library: @destination, name: "design")
    ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user,
      destination_folder: design
    )

    second = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user,
      destination_folder: design
    )

    assert_equal "design/helper-2", second.path
  end

  test "copied required skills stay at the destination root" do
    make_skill("formatter")
    prompt = make_prompt("Summarize.md", skills: ["formatter/SKILL.md"])

    inbox = create_folder!(library: @destination, name: "inbox")
    copy = ContentItemCopier.call(
      origin: prompt, destination_library: @destination, user: @user,
      destination_folder: inbox
    )

    assert_equal "inbox/Summarize.md", copy.path
    # The requirement is a dependency, not the thing the user filed.
    required = copy.content_item.required_skills.first
    assert_equal "formatter", required.name
    assert_nil required.parent_id
    assert_equal ["../formatter/SKILL.md"], declared_paths(copy.content_item)
  end

  # ---------------------------------------------------------------------------
  # Attachments
  # ---------------------------------------------------------------------------

  # An attachment's payload is a pointer, so a plain deep_dup would leave the
  # copy reading the *origin library's* object — one library's file silently
  # backing another's, and a broken copy the moment the origin is deleted. The
  # bytes are duplicated into a key the destination owns instead.
  test "copying an attachment duplicates the bytes into a key the copy owns" do
    bytes = sample_png
    origin = AttachmentManager.create!(
      library: @origin_library, name: "diagram.png", user: @author,
      io: StringIO.new(bytes), byte_size: bytes.bytesize, content_type: "image/png"
    )

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user
    )

    assert_equal "attachment", copy.item.kind
    assert_equal @destination.id, copy.item.library_id
    refute_equal origin.storage_key, copy.storage_key, "the copy must not point at the origin's object"
    assert_equal bytes, copy.body, "the bytes came with it"
    assert_equal bytes.bytesize, copy.byte_size
    assert_equal "image/png", copy.content_type
  end

  # The pointer is rebuilt for this host's storage rather than inherited, so it
  # never carries a bucket the copy does not use — and never an empty one.
  test "the copied pointer describes the destination's storage, not the origin's" do
    # A named binary type, so this exercises the pointer path — a small text
    # file has no pointer to rebuild, it carries its bytes (see below).
    bytes = sample_png
    origin = AttachmentManager.create!(
      library: @origin_library, name: "tiny.png", user: @author,
      io: StringIO.new(bytes), byte_size: bytes.bytesize, content_type: "image/png"
    )

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user
    )
    file = copy.item.current_payload["file"]

    assert_equal AttachmentPointer.provider, file["provider"]
    if FactorinLibrary.storage.bucket
      assert_equal FactorinLibrary.storage.bucket, file["bucket"]
    else
      refute file.key?("bucket"), "a local pointer names no bucket"
    end
    AttachmentSchemaV1.validate!(copy.item.current_payload)
  end

  # A small text attachment keeps its bytes in its own payload, so copying the
  # row copies the file. There is no key to duplicate and no way for the copy
  # to end up reading the origin library's object — the failure mode the
  # pointer path has to work to avoid.
  test "copying an inline attachment carries the bytes, not a pointer" do
    origin = AttachmentManager.create!(
      library: @origin_library, name: "analyze.py", user: @author,
      io: StringIO.new("print('hi')\n"), byte_size: 12, content_type: "text/x-python"
    )
    assert origin.inline?, "a small .py belongs in the payload"

    copy = ContentItemCopier.call(
      origin: origin, destination_library: @destination, user: @user
    )
    file = copy.item.current_payload["file"]

    assert_equal "inline", file["provider"]
    refute file.key?("key"), "an inline file has nowhere else to be looked for"
    assert_equal "print('hi')\n", copy.body
    AttachmentSchemaV1.validate!(copy.item.current_payload)
  end

  private

  # A skill in the origin library, by its author. Answers the Skill.
  def make_skill(name, integrations: [])
    Skill.facade_from(create_skill!(library: @origin_library, name: name, user: @author, integrations: integrations))
  end

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @origin_library, name: name, folder: folder, user: @author, **declaration)
  end

  def declared_paths(item)
    RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(item)).skill_paths
  end
end
