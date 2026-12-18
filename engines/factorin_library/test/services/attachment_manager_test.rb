# frozen_string_literal: true

require "test_helper"

# Writing attachments, on whatever storage the host is configured with
# (FactorinLibrary.config.storage).
class AttachmentManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Attachments", owner: @user)
    @png = sample_png
  end

  def create_attachment(name: "diagram.png", bytes: nil, folder: nil, source: "editor")
    create_attachment!(library: @library, name: name, bytes: bytes || @png,
      folder: folder, user: @user, source: source)
  end

  def storage = FactorinLibrary.storage

  test "create! stores the bytes in storage and the pointer in the version" do
    attachment = create_attachment

    assert_equal "attachment", attachment.item.kind
    assert_equal "diagram.png", attachment.name
    assert_equal "image/png", attachment.content_type
    assert_equal @png.bytesize, attachment.byte_size
    assert attachment.storage_key.present?, "an attachment must carry a storage key"
    assert_equal @png, attachment.body
  end

  # The layout every host shares: library first, then kind, then the item and
  # its version. Every stored key has this shape, so it resolves unchanged
  # whichever adapter reads it.
  test "a version's key is under its library, by item and version number" do
    attachment = create_attachment

    expected = FactorinLibrary::Storage.prefixed_key("libraries/#{@library.id}/attachments/#{attachment.id}/1.png")
    assert_equal expected, attachment.storage_key
  end

  # Binary bytes always go to storage, however few of them there are: the
  # payload is JSON, and a PNG has no representation in it.
  test "a small binary attachment still points at storage" do
    attachment = create_attachment(name: "tiny.png", bytes: "x")

    payload = attachment.item.current_payload
    refute attachment.inline?
    assert payload.dig("file", "key").present?
    assert_equal 1, payload.dig("file", "byte_size")
  end

  # ── Small text lives in the payload ──────────────────────────────────────
  #
  # Every non-markdown file in the library is an attachment, so most
  # attachments are source files. A 1 KB analyze.py has no business being a
  # stored object: it would cost a round trip on every read and on every skill
  # materialization.

  def create_text(name: "analyze.py", body: "print('hi')\n", content_type: "text/x-python")
    create_attachment!(library: @library, name: name, bytes: body,
      content_type: content_type, user: @user)
  end

  test "a small text attachment keeps its bytes in the payload" do
    attachment = create_text

    assert attachment.inline?
    assert_equal "print('hi')\n", attachment.text
    assert_equal "print('hi')\n", attachment.body
    assert_nil attachment.storage_key
    AttachmentSchemaV1.validate!(attachment.item.current_payload)
  end

  # download_url is how a caller decides to redirect to storage; nil sends it
  # to #body instead, which for an inline file is already in hand.
  test "an inline attachment has no storage URL to redirect to" do
    assert_nil create_text.download_url
  end

  test "text past the threshold goes to storage like anything else" do
    body = "x" * (AttachmentManager.inline_threshold_size + 1)
    attachment = create_text(name: "big.py", body: body)

    refute attachment.inline?
    assert attachment.storage_key.present?
    assert_equal body, attachment.body
  end

  # The threshold is the configuration's, read on every write.
  test "the inline threshold follows the configuration" do
    before = FactorinLibrary.config.attachment_inline_bytes
    FactorinLibrary.config.attachment_inline_bytes = 4
    refute create_text(name: "five.py", body: "12345").inline?
    assert create_text(name: "four.py", body: "1234").inline?
  ensure
    FactorinLibrary.config.attachment_inline_bytes = before
  end

  # Marcel answers application/octet-stream for an extension it does not know —
  # .toml, .lock, .env — so those are decided by their bytes rather than
  # excluded for want of a name.
  test "an unrecognized extension holding text is still inlined" do
    attachment = create_text(name: "config.toml", body: "a = 1\n",
      content_type: "application/octet-stream")

    assert attachment.inline?
  end

  # A binary that happens to parse as UTF-8 must not be inlined on that
  # accident; the type is what rules it out first.
  test "a named binary type is never inlined, whatever its bytes parse as" do
    bytes = "not really a picture\n"
    assert bytes.dup.force_encoding(Encoding::UTF_8).valid_encoding?,
      "these bytes parse as UTF-8, which is the trap"

    refute create_attachment(bytes: bytes).inline?
  end

  test "the version pointer records everything the schema requires" do
    attachment = create_attachment
    file = attachment.item.current_payload["file"]

    AttachmentSchemaV1::REQUIRED_FILE_KEYS.each do |key|
      assert file[key].present? || file[key] == 0, "pointer is missing #{key}"
    end
    assert_equal AttachmentSchemaV1::VERSION, attachment.item.current_version.schema_version
  end

  # A bucket is an s3 fact. On a disk the pointer says so and names nothing,
  # rather than carrying an empty string that reads as a bucket.
  test "the pointer names the adapter's provider, and a bucket only when it has one" do
    file = create_attachment.item.current_payload["file"]

    assert_equal storage.provider, file["provider"]
    if storage.bucket
      assert_equal storage.bucket, file["bucket"]
    else
      refute file.key?("bucket"), "a pointer to a disk has no bucket to name"
    end
  end

  # The point of a key per version: an older version stays downloadable after a
  # newer one replaces it. A deliberate save is source "editor", which never
  # coalesces, so every replacement mints a key and leaves the previous bytes
  # addressable — this is the whole of what makes rollback work.
  test "replacing the bytes writes a new version at a new key, leaving the old one readable" do
    attachment = create_attachment
    first_key = attachment.storage_key

    AttachmentManager.update!(
      item_id: attachment.id, user: @user,
      io: StringIO.new("replacement"), byte_size: 11, content_type: "image/png"
    )

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal 2, reloaded.item.current_version.version_number
    refute_equal first_key, reloaded.storage_key, "each version needs its own key"
    assert_equal "replacement", reloaded.body
    # The prior version still points at bytes that are there.
    assert_equal @png, storage.get(key: first_key)
  end

  test "a rename does not touch storage" do
    attachment = create_attachment
    key = attachment.storage_key

    AttachmentManager.update!(item_id: attachment.id, user: @user, name: "renamed.png")

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal "renamed.png", reloaded.name
    assert_equal key, reloaded.storage_key
    assert_equal 1, reloaded.item.current_version.version_number
  end

  test "a declared size over the ceiling is rejected before anything is uploaded" do
    assert_raises(AttachmentManager::TooLargeError) do
      AttachmentManager.create!(
        library: @library, name: "huge.bin", user: @user,
        io: StringIO.new("x"), byte_size: AttachmentManager.max_size + 1
      )
    end
    assert_nil ContentItem.find_by(library: @library, name: "huge.bin")
  end

  # A body longer than it declared is held to the ceiling as it streams, and
  # nothing of it is left behind.
  test "a body over the configured ceiling is refused as it streams" do
    before = FactorinLibrary.config.attachment_max_bytes
    FactorinLibrary.config.attachment_max_bytes = 10

    assert_raises(AttachmentManager::TooLargeError) do
      AttachmentManager.create!(library: @library, name: "long.png", user: @user,
        io: StringIO.new("x" * 11), byte_size: 0, content_type: "image/png")
    end
    assert_nil ContentItem.find_by(library: @library, name: "long.png")
  ensure
    FactorinLibrary.config.attachment_max_bytes = before
  end

  # A small text body is kept inline rather than in storage, and is held to
  # the ceiling by its bytes all the same, whatever size it declared.
  test "a text body over the ceiling is refused even when it would be inlined" do
    before = FactorinLibrary.config.attachment_max_bytes
    FactorinLibrary.config.attachment_max_bytes = 10

    assert_raises(AttachmentManager::TooLargeError) do
      AttachmentManager.create!(library: @library, name: "long.txt", user: @user,
        io: StringIO.new("x" * 11), byte_size: 1, content_type: "text/plain")
    end
    assert_nil ContentItem.find_by(library: @library, name: "long.txt")
  ensure
    FactorinLibrary.config.attachment_max_bytes = before
  end

  test "create! indexes the attachment so listings can find it" do
    folder = create_folder!(library: @library, name: "Diagrams")
    attachment = create_attachment(folder: folder)

    index = AttachmentIndex.find_by(content_item_id: attachment.id)
    assert index.present?
    assert_equal attachment.path, index.path
    assert_equal "image/png", index.content_type
    assert_equal @png.bytesize, index.byte_size
  end

  test "archive! flags the index row and drops it from the active scope" do
    attachment = create_attachment
    AttachmentManager.archive!(item_id: attachment.id)

    assert_nil AttachmentIndex.active.find_by(content_item_id: attachment.id)
    assert AttachmentIndex.find_by(content_item_id: attachment.id).is_archived
  end

  test "move_to_folder! moves the row without rewriting storage" do
    attachment = create_attachment
    key = attachment.storage_key
    folder = create_folder!(library: @library, name: "Moved")

    AttachmentManager.move_to_folder!(item_id: attachment.id, folder: folder)

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal folder.id, reloaded.folder_id
    assert_equal key, reloaded.storage_key
    assert_equal "#{folder.path}/diagram.png", AttachmentIndex.find_by(content_item_id: attachment.id).path
  end

  # `attachment_indexes` cascades on delete, as its siblings do: without a
  # delete rule on its foreign keys the index row would refuse to let its
  # content item go, and an attachment could not be deleted.
  test "destroying an attachment takes its index row with it" do
    attachment = create_attachment

    assert_difference -> { AttachmentIndex.count }, -1 do
      AttachmentManager.destroy!(item_id: attachment.id)
    end
    refute ContentItem.exists?(attachment.id)
  end

  # ── Staged uploads ───────────────────────────────────────────────────────
  #
  # Bytes that arrived in storage without passing through the host, at a
  # scratch key, are moved into the version's own key and the scratch object
  # removed.

  test "staged bytes are adopted into the version's key" do
    staged_key = FactorinLibrary::Storage.prefixed_key("staging/#{SecureRandom.uuid}")
    storage.put(key: staged_key, io: StringIO.new("%PDF-1.7\n"), content_type: "application/octet-stream")

    attachment = AttachmentManager.create!(library: @library, name: "paper.pdf", user: @user,
      staged_key: staged_key, content_type: "application/pdf")

    file = attachment.item.current_payload["file"]
    assert_equal "%PDF-1.7\n", attachment.body
    assert_equal 9, file["byte_size"]
    assert_equal "application/pdf", file["content_type"]
    assert file["etag"].start_with?(AttachmentManager::UNHASHED_ETAG_PREFIX)
    refute storage.exists?(key: staged_key), "the staged object is removed once adopted"
  end

  test "staged bytes over the ceiling are refused and removed" do
    staged_key = FactorinLibrary::Storage.prefixed_key("staging/#{SecureRandom.uuid}")
    storage.put(key: staged_key, io: StringIO.new("x" * 11), content_type: "application/octet-stream")
    before = FactorinLibrary.config.attachment_max_bytes
    FactorinLibrary.config.attachment_max_bytes = 10

    assert_raises(AttachmentManager::TooLargeError) do
      AttachmentManager.create!(library: @library, name: "big.bin", user: @user, staged_key: staged_key)
    end
    refute storage.exists?(key: staged_key)
  ensure
    FactorinLibrary.config.attachment_max_bytes = before
  end

  # ── Objects that no row names ────────────────────────────────────────────
  #
  # Storage does not roll back with the database and is not destroyed with
  # it, so each of these is a way bytes could outlive every row.

  def stored?(key) = storage.exists?(key: key)

  # A mirror sync puts every file's write inside one transaction; a sync that
  # fails late rolls back the rows, and must not keep what it had uploaded.
  test "an attachment created inside a transaction that rolls back takes its object with it" do
    key = nil
    ActiveRecord::Base.transaction do
      key = create_attachment(name: "go.mod").storage_key
      assert stored?(key)
      raise ActiveRecord::Rollback
    end

    assert_not stored?(key)
  end

  test "a replacement rolled back with its transaction deletes only the new bytes" do
    attachment = create_attachment
    kept = attachment.storage_key
    replaced = nil
    ActiveRecord::Base.transaction do
      replaced = AttachmentManager.update!(item_id: attachment.id, user: @user,
        io: StringIO.new("replacement"), byte_size: 11, content_type: "image/png").storage_key
      raise ActiveRecord::Rollback
    end

    assert_not_equal kept, replaced
    assert_not stored?(replaced)
    assert stored?(kept)
  end

  test "a hard-deleted attachment deletes the objects its versions named" do
    attachment = create_attachment
    first = attachment.storage_key
    second = AttachmentManager.update!(item_id: attachment.id, user: @user,
      io: StringIO.new("replacement"), byte_size: 11, content_type: "image/png").storage_key

    AttachmentManager.destroy!(item_id: attachment.id)

    assert_not stored?(first)
    assert_not stored?(second)
  end

  # A rollback version names the bytes of the version it restored, so the
  # object stays for as long as any version names it.
  test "a destroyed version leaves an object another version still names" do
    attachment = create_attachment
    version = attachment.item.current_version
    shared = ContentVersion.create!(content_item: attachment.item, version_number: 2, schema_version: "1.0",
      source: "rollback", user: @user, rollback_content_version: version, payload: version.payload)

    shared.destroy!

    assert stored?(attachment.storage_key)
  end

  # A pointer copied in from another store names that store's bucket; its
  # object is not this store's to delete.
  test "a destroyed version leaves an object in another bucket alone" do
    attachment = create_attachment
    key = attachment.storage_key
    version = attachment.item.current_version
    foreign = version.payload.deep_dup
    foreign["file"]["bucket"] = "somebody-elses-bucket"
    version.update_column(:payload, foreign)

    storage.stub(:bucket, "this-hosts-bucket") do
      storage.stub(:delete, ->(**) { flunk "deleted an object in another bucket" }) do
        AttachmentManager.destroy!(item_id: attachment.id)
      end
    end
  ensure
    # Read before the destroy: the item and its versions are gone after it.
    storage.delete(key: key) if key
  end

  # ── Coalescing ───────────────────────────────────────────────────────────
  #
  # Replacing an attachment's bytes goes through the same coalescing rule as
  # every other kind (ContentVersion::COALESCE_WINDOWS). What is specific to
  # attachments is that a coalesced write must land at the *same* version's
  # key, or the object it points at would go stale on the second write.

  test "a drive write inside the coalesce window reuses the version and its key" do
    attachment = create_attachment(source: "drive")
    key_v1 = attachment.storage_key

    AttachmentManager.update!(
      item_id: attachment.id, user: @user, source: "drive",
      io: StringIO.new("edited"), byte_size: 6, content_type: "image/png"
    )

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal 1, reloaded.item.current_version.version_number
    assert_equal key_v1, reloaded.storage_key
    assert_equal "edited", reloaded.body
  end

  test "a drive write outside the coalesce window creates a new version at a new key" do
    attachment = create_attachment(source: "drive")
    key_v1 = attachment.storage_key
    v1_time = attachment.item.current_version.created_at

    travel_to(v1_time + ContentVersion::COALESCE_WINDOW + 1.minute) do
      AttachmentManager.update!(
        item_id: attachment.id, user: @user, source: "drive",
        io: StringIO.new("edited"), byte_size: 6, content_type: "image/png"
      )
    end

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal 2, reloaded.item.current_version.version_number
    refute_equal key_v1, reloaded.storage_key
  end

  # Keys are built from the layout of the day, so a version written under an
  # earlier one is overwritten where it is rather than at a freshly built key
  # that nothing would ever clean up after.
  test "a coalesced write overwrites the version's stored key, whatever its layout" do
    attachment = create_attachment(source: "drive")
    version = ContentItem.find(attachment.id).current_version
    old_key = "attachments/#{@library.id}/#{attachment.id}/#{version.version_number}.png"
    storage.copy(src_key: version.payload.dig("file", "key"), dest_key: old_key)
    version.replace_payload!(version.payload.merge("file" => version.payload["file"].merge("key" => old_key)))

    AttachmentManager.update!(
      item_id: attachment.id, user: @user, source: "drive",
      io: StringIO.new("second-write"), byte_size: 12, content_type: "image/png"
    )

    reloaded = Attachment.facade_from(ContentItem.find(attachment.id))
    assert_equal old_key, reloaded.storage_key
    assert_equal "second-write", reloaded.body
  ensure
    storage.delete(key: old_key) if old_key
  end
end
