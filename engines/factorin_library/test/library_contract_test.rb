require "test_helper"

# The library core's contract, run in every host against its own database and
# its own identity. It calls only shared
# code, the builders (FactorinLibrary::TestBuilders) and what a host supplies
# (FactorinLibrary::TestHost).
#
# Nothing here is stubbed but one thing, on purpose: the last test closes a
# library through Library#read_only?, the one predicate a host may answer, to
# show what that can and cannot change.
class LibraryContractTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "a member creates a library and a note revises it and reads both versions" do
    owner = create_login!(email: email_for("owner"))

    library = create_library!(name: "Field notes", owner: owner)
    reachable = ReachableLibraries.for(owner)
    assert_equal library, reachable.find!(library.slug)
    assert reachable.writable?(library)

    note = NoteManager.create!(library: library, user: owner, name: "Plan",
      body: "First draft", source: "api")
    assert ContentAccess.for(owner, note.item).editable?

    NoteManager.update!(item_id: note.id, user: owner, body: "Second draft",
      source: "api", message: "Tighten the plan")

    item = ContentItem.find(note.id)
    assert_equal library, item.library
    assert_equal "Plan.md", item.path
    assert_equal "Second draft\n", item.current_payload["body"]
    versions = item.content_versions.order(:version_number).to_a
    assert_equal [1, 2], versions.map(&:version_number)
    assert_equal ["First draft\n", "Second draft\n"], versions.map { it.payload["body"] }
    assert_equal [owner.id] * 2, versions.map(&:user_id)
    assert_equal %w[api api], versions.map(&:source)
    assert_equal "Tighten the plan", versions.last.message
    refute_equal versions.first.checksum, versions.last.checksum
    assert_equal "Plan.md", NoteIndex.find_by!(content_item_id: item.id).path

    assert_enqueued_with(job: ComputeContentVersionDiffJob, args: [versions.last.id])
    perform_enqueued_jobs(only: ComputeContentVersionDiffJob)
    assert_includes versions.last.reload.diff, "Second draft"
  end

  # A prompt works in every host as a note does, and what it requires is
  # projected from its file: a skill resolves everywhere, an integration
  # only where the host resolves integrations
  # (FactorinLibrary.config.resolve_integration). A host without them skips
  # the reference, with no row and no issue, and leaves it in the file.
  test "a prompt requires a skill and an integration is revised and reads both versions" do
    owner = create_login!(email: email_for("owner"))
    library = create_library!(name: "Field notes", owner: owner)
    tools = Folder.create!(library: library, name: "Tools")
    skill = Folder.create!(library: library, parent: tools, name: "summarize-mail", kind: "skill")
    mail = Folder.create!(library: library, name: "Mail")
    reference = integration_reference
    skill_path = "../Tools/summarize-mail/SKILL.md"
    declaration = RequirementsDeclaration.build(integrations: [reference], skills: [skill_path])

    prompt = PromptManager.create!(library: library, folder: mail, user: owner, name: "Triage",
      body: "Sort the inbox", source: "api", user_frontmatter: {"metadata" => {RequirementsDeclaration::KEY => declaration}})
    assert ContentAccess.for(owner, prompt.item).editable?

    PromptManager.update!(item_id: prompt.id, user: owner, body: "Sort the inbox by sender",
      source: "api", message: "Say how")

    item = ContentItem.find(prompt.id)
    assert_equal "prompt", item.kind
    assert_equal "Mail/Triage.md", item.path
    assert_equal "Sort the inbox by sender\n", Prompt.facade_from(item).body
    versions = item.content_versions.order(:version_number).to_a
    assert_equal [1, 2], versions.map(&:version_number)
    assert_equal ["Sort the inbox\n", "Sort the inbox by sender\n"], versions.map { it.payload["body"] }
    assert_equal [owner.id] * 2, versions.map(&:user_id)
    assert_equal "Say how", versions.last.message
    assert_equal "Mail/Triage.md", PromptIndex.find_by!(content_item_id: item.id).path

    # The declaration is in both versions as written, whatever this host
    # makes of it.
    versions.each do |version|
      written = RequirementsDeclaration.from_frontmatter(version.payload["user_frontmatter"])
      assert_equal [skill_path], written.skill_paths
      assert_equal [reference], written.integrations
    end

    assert_equal skill, item.content_requirements.find_by!(reference: skill_path).requirement
    result = RequirementsProjector.read(item)
    assert_equal [skill], result.skills
    assert_empty result.issues

    if (resolver = FactorinLibrary.config.resolve_integration)
      integration = resolver.call(reference)
      assert integration, "the host resolves the reference it supplied"
      assert_equal integration, item.content_requirements.find_by!(reference: reference.values.first).requirement
      assert_equal [integration], result.integrations
      assert_equal 2, item.content_requirements.count
    else
      assert_empty result.integrations
      assert_equal [skill_path], item.content_requirements.pluck(:reference)
    end
  end

  # A skill is a folder and its SKILL.md: every save to a file in it records
  # a whole-skill version (RecordSkillVersionJob), a rollback writes the files
  # back and records the result, and archiving it takes the grants on it.
  test "a skill is created, revised, rolled back and archived, and its grants go with it" do
    owner = create_login!(email: email_for("owner"))
    reader = create_login!(email: email_for("custom"))
    library = create_library!(name: "Field notes", owner: owner)

    skill = SkillManager.create!(library: library, user: owner, name: "Summarize Mail",
      description: "Summarizes an inbox", body: "Read every thread.")
    folder = skill.folder
    assert folder.skill?
    assert_equal "summarize-mail", folder.name
    manifest = folder.content_items.find_by!(name: SkillMd::FILENAME)
    assert_equal "summarize-mail/SKILL.md", manifest.path
    assert SkillIndex.exists?(folder_id: folder.id), "the skill is indexed"
    perform_enqueued_jobs(only: RecordSkillVersionJob)
    assert_equal [1], folder.skill_versions.pluck(:version_number)

    SkillManager.update!(skill_id: folder.id, user: owner, body: "Read every thread, newest first.", source: "api")
    perform_enqueued_jobs(only: RecordSkillVersionJob)
    assert_equal "Read every thread, newest first.", Skill.facade_from(folder.reload).body.strip
    assert_equal [1, 2], folder.skill_versions.order(:version_number).pluck(:version_number)
    assert_equal [1, 2], manifest.content_versions.order(:version_number).pluck(:version_number)

    rolled = SkillVersioner.rollback!(folder, to_version_number: 1, user: owner)
    assert_equal 3, rolled.version_number
    assert_equal "rollback", rolled.source
    assert_equal folder.skill_versions.find_by!(version_number: 1).checksum, rolled.checksum
    assert_equal "Read every thread.", Skill.facade_from(folder.reload).body.strip
    assert_equal "rollback", manifest.reload.current_version.source

    membership = LibraryMembership.create!(library: library, user: reader, role: "custom")
    grant = LibraryGrant.create!(library: library, library_membership: membership, folder: folder, role: "viewer")
    assert ContentAccess.for(reader, manifest).read_only?

    SkillManager.archive!(skill_id: folder.id, user: owner)

    assert folder.reload.is_archived?
    assert manifest.reload.is_archived?
    assert SkillIndex.find_by!(folder_id: folder.id).is_archived?
    refute LibraryGrant.exists?(grant.id), "no grant names an archived folder"
    assert_equal :none, ContentAccess.for(reader, manifest).level
    refute Folder.active.skills.exists?(folder.id)
  end

  test "the creator is the first admin" do
    owner = create_login!(email: email_for("owner"))
    library = create_library!(name: "Field notes", owner: owner)

    membership = LibraryMembership.find_by!(library: library, user: owner)
    assert_equal "admin", membership.role
    assert_includes owner.libraries, library
    assert_includes library.admins, owner
  end

  test "libraries are isolated and a viewer reads without writing" do
    owner = create_login!(email: email_for("owner"))
    outsider = create_login!(email: email_for("outsider"))
    viewer = create_login!(email: email_for("viewer"))
    library = create_library!(name: "Field notes", owner: owner)
    elsewhere = create_library!(name: "Elsewhere", owner: outsider)
    LibraryMembership.create!(library: library, user: viewer, role: "viewer")
    note = NoteManager.create!(library: library, user: owner, name: "Plan", body: "Ours", source: "api")
    theirs = NoteManager.create!(library: elsewhere, user: outsider, name: "Plan", body: "Theirs", source: "api")

    assert_equal :none, ContentAccess.for(outsider, note.item).level
    assert_equal :none, ContentAccess.for(owner, theirs.item).level
    assert_raises(ReachableLibraries::NotAMemberError) { ReachableLibraries.for(outsider).find!(library.slug) }
    refute ReachableLibraries.for(outsider).content_items.exists?(id: note.id)
    refute ReachableLibraries.for(owner).content_items.exists?(id: theirs.id)

    access = ContentAccess.for(viewer, note.item)
    assert access.read_only?
    refute access.allows?(:edit)
    refute ReachableLibraries.for(viewer).writable?(library)
    assert_raises(RoleGuard::Refused) do
      NoteManager.update!(item_id: note.id, user: viewer, body: "Changed", source: "api")
    end
    assert_equal "Ours\n", note.item.reload.current_payload["body"]
  end

  test "a custom member reads the granted folder and nothing else" do
    owner = create_login!(email: email_for("owner"))
    reader = create_login!(email: email_for("custom"))
    library = create_library!(name: "Field notes", owner: owner)
    shared = Folder.create!(library: library, name: "Shared")
    inside = NoteManager.create!(library: library, folder: shared, user: owner, name: "Brief", body: "For the client", source: "api")
    outside = NoteManager.create!(library: library, user: owner, name: "Private", body: "Not shared", source: "api")

    membership = LibraryMembership.create!(library: library, user: reader, role: "custom")
    assert_equal :none, ContentAccess.for(reader, inside.item).level, "a custom member reaches nothing without a grant"
    assert ReachableLibraries.for(reader).reaches?(library)
    assert_empty ReachableLibraries.for(reader).content_items.where(library_id: library.id)

    LibraryGrant.create!(library: library, library_membership: membership, folder: shared, role: "viewer")
    access = ContentAccess.for(reader, inside.item)
    assert access.read_only?
    assert access.histories?, "history goes with reading"
    assert_equal :none, ContentAccess.for(reader, outside.item).level

    reachable = ReachableLibraries.for(reader)
    refute reachable.whole?(library)
    refute reachable.writable?(library)
    assert_equal [inside.id], reachable.content_items.where(library_id: library.id).pluck(:id)
    assert_equal [shared.id], reachable.folders.where(library_id: library.id).pluck(:id)
    assert_raises(RoleGuard::Refused) do
      NoteManager.update!(item_id: inside.id, user: reader, body: "Changed", source: "api")
    end
  end

  test "a viewer with an editor grant writes inside it and nowhere else" do
    owner = create_login!(email: email_for("owner"))
    viewer = create_login!(email: email_for("viewer"))
    library = create_library!(name: "Field notes", owner: owner)
    drafts = Folder.create!(library: library, name: "Drafts")
    inside = NoteManager.create!(library: library, folder: drafts, user: owner, name: "Brief", body: "Ours", source: "api")
    outside = NoteManager.create!(library: library, user: owner, name: "Plan", body: "Ours", source: "api")

    membership = LibraryMembership.create!(library: library, user: viewer, role: "viewer")
    LibraryGrant.create!(library: library, library_membership: membership, folder: drafts, role: "editor")

    assert ContentAccess.for(viewer, inside.item).editable?
    assert ContentAccess.for(viewer, drafts).accepts_children?
    refute ContentAccess.for(viewer, inside.item).allows?(:archive), "an editor grant edits and does not archive"
    assert ContentAccess.for(viewer, outside.item).read_only?
    refute ReachableLibraries.for(viewer).writable?(library), "the library as a whole is still a viewer's"

    NoteManager.update!(item_id: inside.id, user: viewer, body: "Theirs", source: "api")
    assert_equal "Theirs\n", inside.item.reload.current_payload["body"]
    created = NoteManager.create!(library: library, folder: drafts, user: viewer, name: "New", body: "Made here", source: "api")
    assert_equal "Drafts/New.md", created.item.path

    assert_raises(RoleGuard::Refused) do
      NoteManager.update!(item_id: outside.id, user: viewer, body: "Changed", source: "api")
    end
    assert_raises(RoleGuard::Refused) do
      NoteManager.create!(library: library, user: viewer, name: "Loose", body: "At the root", source: "api")
    end
    assert_equal "Ours\n", outside.item.reload.current_payload["body"]
  end

  test "a note is found by search, converted to a prompt and back, and its folder deleted" do
    owner = create_login!(email: email_for("owner"))
    library = create_library!(name: "Field notes", owner: owner)
    drafts = FolderManager.create!(library: library, name: "Drafts")
    note = NoteManager.create!(library: library, folder: drafts, user: owner, name: "Brief",
      body: "Ask about the harbor survey", source: "api")
    NoteManager.create!(library: library, user: owner, name: "Plan", body: "Nothing to see", source: "api")

    results = LibrarySearcher.new(library: library, query: "HARBOR").call
    assert_equal [note.id], results.map { it.content_item.id }
    assert_equal [1], results.first.matches.map(&:line_number)

    prompt = ContentItemConverter.convert!(item_id: note.id, to_kind: "prompt", user: owner)
    assert_instance_of Prompt, prompt
    assert PromptIndex.exists?(content_item_id: note.id)
    refute NoteIndex.exists?(content_item_id: note.id)
    back = ContentItemConverter.convert!(item_id: note.id, to_kind: "note", user: owner)
    assert_instance_of Note, back
    item = ContentItem.find(note.id)
    assert_equal "Ask about the harbor survey\n", item.current_payload["body"]
    assert_equal 1, item.content_versions.count, "converting writes no version"

    tree = LibraryFolderTreeBuilder.new(library: library).build
    assert_equal %w[Drafts Plan.md], tree[:children].map { it[:name] }

    drafts.destroy!
    refute ContentItem.exists?(note.id)
    refute ContentVersion.exists?(content_item_id: note.id)
    refute NoteIndex.exists?(content_item_id: note.id)
    assert_equal ["Plan.md"], LibraryFolderTreeBuilder.new(library: library).build[:children].map { it[:name] }
  end

  test "a custom member's tree is their one granted folder, under the passages to it" do
    owner = create_login!(email: email_for("owner"))
    member = create_login!(email: email_for("member"))
    library = create_library!(name: "Field notes", owner: owner)
    clients = Folder.create!(library: library, name: "Clients")
    acme = Folder.create!(library: library, parent: clients, name: "Acme")
    Folder.create!(library: library, parent: clients, name: "Globex")
    NoteManager.create!(library: library, folder: acme, user: owner, name: "Brief", body: "Ours", source: "api")
    NoteManager.create!(library: library, folder: clients, user: owner, name: "Rates", body: "Private", source: "api")
    NoteManager.create!(library: library, user: owner, name: "Plan", body: "Private", source: "api")
    membership = LibraryMembership.create!(library: library, user: member, role: "custom")
    LibraryGrant.create!(library: library, library_membership: membership, folder: acme, role: "viewer")

    tree = LibraryFolderTreeBuilder.new(library: library, view: VisibleLibrary.for(member, library)).build

    assert tree[:read_only]
    assert_equal ["Clients"], tree[:children].map { it[:name] }
    passage = tree[:children].first
    assert passage[:passage], "Clients is only the way to Acme"
    assert_equal ["Acme"], passage[:children].map { it[:name] }, "no sibling and no file of a passage"
    granted = passage[:children].first
    refute granted[:passage]
    assert_equal "Clients/Acme", granted.dig(:ref, :path)
    assert_equal ["Brief.md"], granted[:children].map { it[:name] }
    assert granted[:files][:read_only], "a viewer grant reads"
  end

  test "a host may close a library to writes but cannot open one" do
    owner = create_login!(email: email_for("owner"))
    viewer = create_login!(email: email_for("viewer"))
    outsider = create_login!(email: email_for("outsider"))
    library = create_library!(name: "Field notes", owner: owner)
    LibraryMembership.create!(library: library, user: viewer, role: "viewer")
    item = NoteManager.create!(library: library, user: owner, name: "Plan", body: "Ours", source: "api").item

    refute library.read_only?, "the core closes nothing on its own"
    assert ContentAccess.for(owner, item).editable?
    assert ContentAccess.for(viewer, item).read_only?, "an open library does not widen a viewer"
    assert_equal :none, ContentAccess.for(outsider, item).level, "an open library does not admit an outsider"

    item.library.define_singleton_method(:read_only?) { true }
    assert ContentAccess.for(owner, item).read_only?
    assert ContentAccess.for(viewer, item).read_only?
    assert_equal :none, ContentAccess.for(outsider, item).level
    refute ReachableLibraries.for(owner).writable?(item.library)
  end

  # An attachment's bytes, through whichever adapter the host configured
  # (FactorinLibrary.config.storage): a disk on the library server by
  # default, and the S3 test store in CI.
  test "an attachment is stored, read back, copied, revised and deleted on the host's storage" do
    attachment_round_trip(FactorinLibrary.storage)
  end

  # The same on an S3-compatible store, whichever the host configured: the
  # S3 test store in CI, so every host shows the S3 adapter end to end.
  test "an attachment is stored, read back, copied, revised and deleted on an S3-compatible store" do
    s3 = require_s3_test_storage
    with_storage(s3) { attachment_round_trip(s3) }
  end

  private

  def attachment_round_trip(storage)
    owner = create_login!(email: email_for("owner"))
    library = create_library!(name: "Field notes", owner: owner)
    bytes = sample_png

    attachment = AttachmentManager.create!(library: library, user: owner, name: "diagram.png",
      io: StringIO.new(bytes), byte_size: bytes.bytesize, content_type: "image/png", source: "api")
    first_key = attachment.storage_key
    assert_includes first_key, "libraries/#{library.id}/attachments/#{attachment.id}/1.png", "the key is the library's"
    assert_equal storage.provider, attachment.payload.dig("file", "provider")
    assert_equal bytes, Attachment.facade_from(ContentItem.find(attachment.id)).body.b
    assert_equal bytes.bytesize, storage.size(key: first_key)

    # A copy's bytes, staged at a scratch key and adopted by a new item.
    staged = FactorinLibrary::Storage.library_key(library.id, "staged", SecureRandom.uuid)
    storage.copy(src_key: first_key, dest_key: staged)
    copy = AttachmentManager.create!(library: library, user: owner, name: "diagram copy.png",
      staged_key: staged, content_type: "image/png", source: "api")
    assert_equal bytes, copy.body.b
    refute_equal first_key, copy.storage_key
    refute storage.exists?(key: staged), "the scratch key is gone once adopted"

    revised = AttachmentManager.update!(item_id: attachment.id, user: owner, source: "api",
      io: StringIO.new("revised bytes"), byte_size: 13, content_type: "image/png", message: "Redraw")
    assert_equal 2, ContentItem.find(attachment.id).current_version.version_number
    refute_equal first_key, revised.storage_key
    assert_equal "revised bytes", revised.body.b
    assert_equal bytes, storage.get(key: first_key), "the first version's bytes are where it points"

    AttachmentManager.destroy!(item_id: attachment.id)
    refute storage.exists?(key: first_key)
    refute storage.exists?(key: revised.storage_key)
    assert_equal bytes, copy.body.b, "the copy owns its bytes"
  end
end
