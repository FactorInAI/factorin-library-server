# Writes for `kind: "attachment"` content items.
#
# An attachment's payload is a *pointer*, and the rule that makes history work
# is that every version gets its own key: each upload writes a new immutable
# object at a version-derived key, so an old version stays downloadable after a
# newer one has replaced it. Rollback is what that buys — restoring a version
# means pointing at bytes that were never overwritten.
#
# Small text is the one exception, and it is not a hole in the rule: an inline
# pointer carries the bytes themselves (AttachmentSchemaV1.inline_threshold_size)
# rather than a key, so each version still owns its own copy. It exists because
# most attachments are source files, and a 1 KB analyze.py has no business
# costing a round trip on every read.
#
# One place bends it. ContentItemRestorer copies the *pointer* forward,
# so a rollback version and the version it restores name one object between
# them. Safe today because "rollback" is not a coalescing source, so the next
# upload always mints a fresh key rather than overwriting what both point at —
# but any future object-lifecycle work has to know that a key can have two
# referrers, or deleting one version's bytes would empty another's.
class AttachmentManager
  include ContentItemManager::Base

  # The largest attachment kept (FactorinLibrary.config.attachment_max_bytes):
  # an attachment is whatever the person dropped in their library, so this is
  # sized like a file, not like a document.
  def self.max_size = FactorinLibrary.config.attachment_max_bytes

  # Text at or under this stays in the payload instead of going to storage.
  # See AttachmentSchemaV1 for why.
  def self.inline_threshold_size = AttachmentSchemaV1.inline_threshold_size

  # Raised when an upload exceeds max_size. Distinct from
  # FactorinLibrary::Storage::BodyTooLarge so callers can answer "too large"
  # without catching storage errors.
  class TooLargeError < StandardError; end

  # The etag of bytes that were never hashed: a staged upload arrives in
  # storage without passing through the host, and hashing it on a
  # synchronous call is not affordable. The prefix marks the etag as not a
  # SHA-256, and stays as pointers already written spell it.
  UNHASHED_ETAG_PREFIX = "s3:"

  def self.kind = "attachment"

  def self.indexer_class = AttachmentIndexer

  def self.facade_class = Attachment

  def self.schema_class = AttachmentSchemaV1

  # Every version of every attachment gets its own key, so replacing a file
  # never overwrites the object an older version still points at. The name is
  # not in the key — a rename must not have to touch storage
  # (FactorinLibrary::Storage.attachment_key).
  def self.storage_key_for(library_id:, content_item_id:, version_number:, name:)
    FactorinLibrary::Storage.attachment_key(
      library_id: library_id, content_item_id: content_item_id, version_number: version_number, name: name
    )
  end

  # Version 1's bytes. The key is derived from the item, so this has to run
  # after the row exists — which is exactly when the hook is called.
  #
  # `staged_key` is the other way bytes arrive: already in storage, PUT there
  # through an upload URL (FactorinLibrary::Storage#upload_url) at a scratch
  # key, because when the URL is minted there is no item and so no final key
  # to sign.
  def self.initial_payload_for(item:, io: nil, byte_size: nil, content_type: nil, staged_key: nil)
    key = storage_key_for(
      library_id: item.library_id, content_item_id: item.id, version_number: 1, name: item.name
    )
    discard_on_rollback(key)
    return adopt_staged(key: key, staged_key: staged_key, content_type: content_type, name: item.name) if staged_key

    build_payload(
      key: key, io: io, byte_size: byte_size, content_type: content_type, name: item.name
    )
  end

  # Replace the bytes, or nothing.
  #
  # New bytes mean a new version at a new key, unless this write coalesces into
  # the current one (the rule ContentVersion.coalesce_or_create! applies to
  # every kind: same author, within the source's window in
  # ContentVersion::COALESCE_WINDOWS), in which case the upload lands at the
  # *current* version's key so no orphan object is created.
  #
  # Not under a mirror whose changes go to its repository (#staged_apart?):
  # a write there is refused whenever the repository will not take it, and a
  # refusal rolls the version back to a pointer whose object the upload had
  # already replaced. So a coalesced upload there lands at a key of its own,
  # deleted if the write is refused, and the key it replaces is retired only
  # once the write is kept.
  #
  # nil means there is nothing to version: a rename or a visibility change
  # leaves an attachment's bytes exactly where they are, and pointing a second
  # version at the same object would say otherwise.
  def self.next_payload_for(item:, source:, user: nil, attribution: nil, io: nil,
    byte_size: nil, content_type: nil, staged_key: nil)
    return nil unless io || staged_key

    last = item.current_version
    coalescing = ContentVersion.coalesces_into?(last, source, user: user, attribution: attribution)
    version_number = coalescing ? last.version_number : item.next_version_number
    # A coalesced write overwrites the object the version already points at,
    # which may sit under an earlier key layout than the one built today.
    replaced = last.payload.dig("file", "key").presence if coalescing
    apart = coalescing && staged_apart?(item)
    upload_key = (replaced unless apart) || storage_key_for(
      library_id: item.library_id, content_item_id: item.id,
      version_number: apart ? "#{version_number}-#{SecureRandom.hex(4)}" : version_number, name: item.name
    )
    # Only a freshly minted key is ours to clean up on failure — a coalesced
    # write reuses the key a prior, already-persisted version still points at,
    # and deleting that on rollback would corrupt it.
    discard_on_rollback(upload_key) unless upload_key == replaced
    retire_on_commit(replaced) if apart && replaced
    if staged_key
      return adopt_staged(key: upload_key, staged_key: staged_key, content_type: content_type, name: item.name)
    end

    build_payload(
      key: upload_key, io: io, byte_size: byte_size, content_type: content_type, name: item.name
    )
  end

  # Storage does not roll back with the database, so a freshly minted
  # key's object is deleted when the transaction that would have named it rolls
  # back. That is the outermost real transaction, however deep this write sits:
  # a mirror sync puts every file's write inside one, and when it rolls back
  # late every object it uploaded goes with it. An error some caller rescues
  # and commits past leaves the object in place, because a version row written
  # before the error may name it.
  def self.discard_on_rollback(key)
    ActiveRecord::Base.current_transaction.after_rollback { FactorinLibrary.storage.delete(key: key) }
  end
  private_class_method :discard_on_rollback

  # Whether a coalesced upload keeps the object it replaces until the write
  # is kept: under a mirror whose changes go to its repository.
  def self.staged_apart?(item) = MirrorReadOnly.written_back?(item.enclosing_mirror)
  private_class_method :staged_apart?

  # Deletes the object a coalesced upload replaced, once the transaction
  # that re-pointed the version has committed, and only if no version still
  # names it: a rollback's version copies the pointer it restores.
  def self.retire_on_commit(key)
    ActiveRecord::Base.current_transaction.after_commit do
      FactorinLibrary.storage.delete(key: key) unless ContentVersion.where("payload #>> '{file,key}' = ?", key).exists?
    end
  end
  private_class_method :retire_on_commit

  # Stream the IO straight to storage and describe what landed there.
  # byte_size is the caller's Content-Length hint: it bounds the upload but
  # does not decide it, because a chunked request has no trustworthy length.
  def self.build_payload(key:, io:, byte_size:, content_type:, name:)
    declared = byte_size.to_i
    raise TooLargeError, "Attachment exceeds #{max_size} bytes" if declared > max_size

    ct = content_type.presence || Marcel::MimeType.for(name: File.basename(name.to_s)) ||
      "application/octet-stream"

    if (inline = inline_file(io: io, declared: declared, content_type: ct))
      return {"file" => inline}
    end

    etag = begin
      storage.put(key: key, io: io, content_type: ct, max_bytes: max_size)
    rescue FactorinLibrary::Storage::BodyTooLarge
      raise TooLargeError, "Attachment exceeds #{max_size} bytes"
    end

    # Read the size back from storage rather than trusting the hint: a nil here
    # means the object never landed, and a pointer to nothing is worse than a
    # failed upload.
    stored_size = storage.size(key: key)
    raise FactorinLibrary::Storage::UploadError, "Attachment upload for #{key} did not land in storage" if stored_size.nil?

    {
      "file" => AttachmentPointer.describe(
        key: key, content_type: ct, byte_size: stored_size, etag: etag
      )
    }
  end
  private_class_method :build_payload

  # Move bytes a ticket staged into the version's own key and describe them.
  #
  # Storage's size is authoritative: an upload URL carries no length limit, so
  # the cap cannot be held at the door and is held here instead, with the
  # staged object deleted either way. The check and the copy are one operation
  # rather than two, because the upload URL stays usable until it expires: the
  # size is read from a head and the copy is made conditional on that head's
  # etag, so an object swapped in between the two is refused rather than
  # adopted at a size nobody checked.
  #
  # The copy names the content type instead of inheriting the source's. Nothing
  # signs a Content-Type onto the upload URL, so what the uploader sent is what
  # storage recorded, and a download URL cannot correct it later — an MP3
  # adopted with the source's metadata is served as octet-stream and will not
  # play. The copy stays inside the store, so no bytes pass through the host.
  #
  # The etag is the UNHASHED_ETAG_PREFIX placeholder a staged upload always
  # gets, and ContentTreeMaterializer#same_bytes? falls back to size when the
  # etag is not a SHA-256.
  def self.adopt_staged(key:, staged_key:, content_type:, name:)
    staged = storage.head(key: staged_key)
    raise FactorinLibrary::Storage::UploadError, "Nothing was uploaded for this ticket" if staged.nil?

    stored_size = staged[:byte_size]
    raise TooLargeError, "Attachment exceeds #{max_size} bytes" if stored_size > max_size

    ct = content_type.presence || Marcel::MimeType.for(name: File.basename(name.to_s)) ||
      "application/octet-stream"
    storage.copy(src_key: staged_key, dest_key: key, content_type: ct, source_etag: staged[:etag])
    {
      "file" => AttachmentPointer.describe(
        key: key, content_type: ct, byte_size: stored_size,
        etag: "#{UNHASHED_ETAG_PREFIX}#{stored_size}"
      )
    }
  ensure
    storage.delete(key: staged_key)
  end
  private_class_method :adopt_staged

  def self.storage = FactorinLibrary.storage
  private_class_method :storage

  # Content types whose bytes are text without being named text/*. Marcel gives
  # a .json application/json and a .sh application/x-sh; both are source files
  # and belong in the payload with the rest.
  TEXTUAL_APPLICATION_TYPES = %w[
    application/json application/xml application/javascript
    application/x-sh application/x-yaml application/toml application/x-ruby
  ].freeze

  # Whether a content type names text. octet-stream counts because it is what
  # Marcel says when it does not recognize the extension — a .toml or a .lock
  # lands there — and the UTF-8 check downstream is what actually decides.
  # A type that names a binary never gets that far, so a small PNG stays in
  # storage even on the rare occasion its bytes parse as UTF-8.
  def self.textual_content_type?(content_type)
    ct = content_type.to_s.split(";").first.to_s.strip.downcase
    ct.start_with?("text/") ||
      TEXTUAL_APPLICATION_TYPES.include?(ct) ||
      ct == "application/octet-stream"
  end

  # The inline record for a small text file, or nil to fall through to storage.
  #
  # Deliberately conservative: it only looks when the type reads as text, the
  # declared size is small and the IO can be rewound. Falling through to
  # storage is never wrong, so this check may give up at any point.
  def self.inline_file(io:, declared:, content_type:)
    return nil unless textual_content_type?(content_type)
    return nil unless declared.positive? && declared <= inline_threshold_size
    return nil unless io.respond_to?(:rewind) && io.respond_to?(:read)

    head = io.read(inline_threshold_size + 1)
    io.rewind
    return nil if head.nil? || head.bytesize > inline_threshold_size
    # The declared size is the caller's word; the ceiling is asked of the bytes.
    # Over it, fall through to storage, whose bounded put refuses them.
    return nil if head.bytesize > max_size

    # The payload is JSON, so an inline record has to survive a round trip
    # through it intact.
    text = TextBytes.decode(head) or return nil

    AttachmentPointer.describe_inline(content: text, content_type: content_type)
  end
  private_class_method :inline_file
end
