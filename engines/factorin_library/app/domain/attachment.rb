# A file that is not text: an image pasted into a note, a PDF dropped into a
# folder, a zip synced down the drive. It is an ordinary content item — it
# lives in a folder, inherits its license, and is
# linkable — and differs from a note only in where its bytes are: in storage
# (FactorinLibrary::Storage), addressed by the pointer in its current version's
# payload, unless it is small text kept in the payload itself.
class Attachment < ContentItemFacade
  def self.kind = "attachment"

  def self.load_by_scope!(library:, path:)
    item = ContentItem.find_by_path(library, path, kind: kind)
    raise ActiveRecord::RecordNotFound, "No attachment at #{path.inspect}" unless item
    facade_from(item)
  end

  def file = payload["file"] || {}

  # Where its bytes are in storage, or nil for an inline file.
  def storage_key = file["key"]

  # A small text file kept in the payload rather than in storage — see
  # AttachmentSchemaV1. Its bytes are already in hand.
  def inline? = file["provider"] == "inline"

  # Opens in the code editor when its bytes are text: bytes that decode as
  # UTF-8.
  # Where the bytes live is no part of it — an HTML page over the inline
  # threshold is in storage and is as editable as one under it.
  def editable_as_text? = !text.nil?

  # The text of this file, or nil when its bytes are not text or are too large
  # to open (FactorinLibrary.config.preview_max_bytes). What the viewer shows as
  # source and what the editor edits; read once, since a stored file's bytes
  # are fetched to answer.
  def text
    return @text if defined?(@text)

    @text = preview_text(max_bytes: FactorinLibrary.config.preview_max_bytes)
  end

  # Whether this file's type admits text, by the same rule that decided whether
  # to store it inline — so a .py is textual whether it came in at 1 KB or
  # 50 KB, and only where it *lives* differs. A file outside the library has no declared
  # type to ask; an attachment's is what spares a PNG's bytes being fetched
  # only to fail to decode.
  def textual? = AttachmentManager.textual_content_type?(content_type)

  # The text a viewer can render, or nil when there is nothing to show as text.
  # Inline bytes are already here; a larger text file is pulled back, which is
  # why this takes a ceiling rather than reading whatever it finds.
  def preview_text(max_bytes:)
    return nil unless textual?
    # The ceiling applies to inline bytes too. It can never bite there — inline
    # means under 8 KB — but a method handed a limit should honor it rather
    # than have two rules depending on where the bytes happen to live.
    return nil if byte_size > max_bytes

    TextBytes.decode(body)
  end

  def content_type = file["content_type"].presence || "application/octet-stream"

  def byte_size = file["byte_size"].to_i

  def etag = file["etag"]

  # Bytes flow from storage to the client without passing through the host
  # wherever the caller can follow a redirect. Nil when the storage adapter
  # mints no URLs (a disk), in which case callers fall back to #body.
  def download_url(expires_in: 60, disposition: nil)
    return nil if inline? || storage_key.blank?

    FactorinLibrary.storage.download_url(key: storage_key, expires_in: expires_in,
      disposition: disposition, content_type: content_type)
  end

  # The bytes, wherever they are. Inline ones are already here; the rest are
  # pulled through the process, which is the path a store without URLs takes,
  # and the one exporters that need the bytes in hand take.
  def body
    # Inline content is UTF-8 by construction — it only got there because its
    # bytes parsed as UTF-8 — so it comes back as text rather than as
    # ASCII-8BIT. The bytes are identical either way; the encoding is what
    # every text caller downstream expects.
    return file["content"].to_s if inline?

    FactorinLibrary.storage.get(key: storage_key)
  end

  # An attachment has no frontmatter to parse — its payload holds no body.
  def frontmatter = {}

  def extract_index
    return false unless item.present? && payload.present?

    {
      content_item_id: item.id,
      created_at: item.created_at,
      updated_at: item.updated_at,
      library_id: item.library_id,
      folder_id: item.folder_id,
      name: item.name,
      path: item.path,
      content_type: content_type,
      byte_size: byte_size,
      is_archived: item.is_archived,
      source: item.enclosing_mirror&.source.presence || "local",
      ai_status: item.ai_status
    }
  end

  def to_param = path
end
