# frozen_string_literal: true

module Attachments
  # Writes an attachment — any file that is not a note or a prompt. Creates the
  # item when no id is given, replaces its bytes with a new
  # version when one is.
  #
  # Two ways in, chosen by who holds the bytes — not by how many there are.
  #
  # Bytes the model already has in its context arrive base64-encoded in the
  # JSON-RPC request as `content_base64`, or, for a text file (a .py, a .csv),
  # as its text in `content`: what factorin_read hands back for one, so a file
  # read as text is written back the same way. That path has a cap of its own well
  # below AttachmentManager.max_size, because a 500 MB attachment is a fine
  # thing to drag into a library and a terrible thing to put through a tool
  # call. The cap is on the channel, not the library.
  #
  # A file on disk takes a door beside the channel — the mirror of ReadTool's
  # download URL — at any size:
  #
  # 1. The caller sends `byte_size` and no bytes, and gets an upload ticket:
  #    the storage adapter's upload URL for a scratch key, and an `upload_id`.
  # 2. The caller PUTs the file there, then calls again with `upload_id`, and
  #    AttachmentManager copies the staged object into the version's own key.
  #
  # The ticket is not gated on size. A file on disk has to be read into the
  # model's context to become `content_base64`, and a model can carry on the
  # order of 100 KB that way — too little for the base64 of an 83 KB MP3.
  # Refusing a ticket for a 300 KB file "because it fits in a tool call" sends
  # the model down the one path that cannot work. So a caller sending
  # `byte_size` is saying "the file is on disk", and that is reason enough.
  #
  # The key is a scratch key because the real one derives from the item id and
  # version number, neither of which exists yet (AttachmentManager.storage_key_for).
  # Everything the confirm needs rides in the signed `upload_id`, so a ticket
  # needs no table, and a caller cannot point one at a key or a folder it did
  # not ask for. A ticket never confirmed leaves an object under
  # STAGING_PREFIX. A bucket's lifecycle rule expires it, because listing that
  # prefix from here would need a bucket listing grant nothing else here uses;
  # a disk has no such rule, so a mint prunes what is left there, at most
  # once a TICKET_TTL (.prune_staging, FactorinLibrary::Storage::Base#prune).
  #
  # Only a store that mints upload URLs (FactorinLibrary::Storage::Base#uploads?)
  # has the ticket at all: a bucket, or a disk whose host serves its transfers
  # (FactorinLibrary::Storage::Transfer). On one that does not, the description and
  # the listed schema offer the inline way alone, up to the inline cap, and a call
  # that asks for a ticket anyway is told to send the bytes inline: a ticket
  # with no URL would be a door that does not open.
  class WriteTool < FactorinLibrary.parent_tool
    # 8 MB of raw bytes by default, ~10.7 MB base64-encoded: a ceiling on what
    # one request body may carry, not a threshold that decides the route. What
    # a model can actually hold inline is far smaller, so in practice this
    # bounds only bytes it generated or decoded itself
    # (FactorinLibrary.config.mcp_inline_bytes).
    def self.max_bytes = FactorinLibrary.config.mcp_inline_bytes

    # Scratch keys for ticketed uploads live here and nowhere else, so one
    # lifecycle rule per deploy prefix expires what an abandoned ticket leaves
    # behind without anything having to go looking for it.
    STAGING_PREFIX = "attachment-uploads"

    # Long enough to push a large file over a slow link, short enough that a
    # leaked URL is not worth much. The upload_id expires with it.
    TICKET_TTL = 1.hour

    # What a call asking for a ticket is told where the store mints no upload
    # URLs: the one way in there is, so the agent can take it.
    def self.no_uploads
      "this library's storage takes no upload by URL, so there is no upload ticket to give. " \
        "Send the file's bytes inline instead: content_base64, or a text file's text as content, " \
        "up to #{max_bytes} bytes. A file over that limit cannot be written through this tool."
    end

    # The arguments that ask for and redeem a ticket, offered only where the
    # store mints upload URLs.
    TICKET_ARGUMENTS = %i[byte_size upload_id].freeze

    # Whether the host's store hands out upload URLs, asked each time rather
    # than at load, since the store is the host's to configure.
    def self.uploads? = FactorinLibrary.storage.uploads?

    def self.human_size(bytes) = ActiveSupport::NumberHelper.number_to_human_size(bytes)
    private_class_method :human_size

    # The arguments, as a store that mints upload URLs takes them (`uploads`)
    # or as one that does not.
    def self.properties_for(uploads:)
      on_disk = uploads ? " For a file on disk send byte_size instead." : ""
      all = {
        id: {type: "string", description: "UUID of an existing attachment to replace (omit to create a new one)"},
        library: library_property,
        folder_id: {type: "string", description: "UUID of the folder to file it in (defaults to the library root; ignored when replacing)"},
        name: {type: "string", description: "Filename including extension (e.g. \"diagram.png\")"},
        content_base64: {type: "string", description: "File bytes, base64-encoded, for bytes already in your context (up to #{human_size(max_bytes)}).#{on_disk}"},
        content: {type: "string", description: "A text file's text, as factorin_read returns it, instead of content_base64 (up to #{human_size(max_bytes)})."},
        content_type: {type: "string", description: "MIME type (optional; inferred from the filename)"},
        byte_size: {type: "integer", description: "Size in bytes of a file on disk, at any size. Send instead of content_base64 to get an upload ticket."},
        upload_id: {type: "string", description: "The upload_id from a ticket, after the file has been PUT to its upload_url. Send it alone to save the file."},
        message: message_property
      }
      uploads ? all : all.except(*TICKET_ARGUMENTS)
    end

    # What the description says, for either kind of store.
    def self.description_for(uploads:)
      what = "Create or replace a file that is not a note or prompt (image, audio, PDF, archive, data file, source code) in the user's #{FactorinLibrary::Brand::NAME} library. " \
        "Replacing keeps the earlier version. "
      unless uploads
        return what + "Send the bytes inline: content_base64 carries them base64-encoded, or content a text file's text, " \
          "up to #{human_size(max_bytes)}. This library's storage takes no upload by URL, so a larger file cannot be written through this tool."
      end

      what + "Two ways to send the bytes: " \
        "with byte_size and no content_base64, the call returns an upload_url that accepts the file by HTTP PUT, and a second call " \
        "with only upload_id saves it; this works at any size up to the #{human_size(AttachmentManager.max_size)} library limit " \
        "and the bytes stay out of the conversation. " \
        "Alternatively content_base64 carries the bytes inline, or content a text file's text, up to #{human_size(max_bytes)}, " \
        "which suits bytes that are already in the conversation and is too large for most files read from disk."
    end

    namespaced_tool_name "write_attachment"
    required_scope "content:write"
    title "Write attachment in #{FactorinLibrary::Brand::NAME} library"
    # Two ways in, described rather than prescribed. The directory reviews
    # (Anthropic's review criteria, OpenAI's plugin guidelines) refuse a
    # description that tells the model how to behave or what other software to
    # run, so this says what each argument does and what comes back, and
    # leaves the choice to the model.
    description description_for(uploads: true)
    annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)
    input_schema(properties: properties_for(uploads: true))

    # The description and the advertised schema follow the store (.uploads?):
    # what was declared above where it mints upload URLs, the inline way alone
    # where it does not. Read when the tool is listed, so a store configured
    # after load is the one described.
    #
    # The schema arguments are checked against is the full one on every store.
    # The gem validates a call before the tool runs, so a closed inline-only
    # schema would refuse byte_size or upload_id on a disk with a bare
    # "unexpected argument", and an agent that asks for a ticket anyway would
    # never hear why there is none, or what to send instead (.no_uploads).
    class << self
      def description(*args) = args.empty? ? description_value : super

      def description_value = uploads? ? super : description_for(uploads: false)

      def advertised_input_schema
        return input_schema_value if uploads?

        MCP::Tool::InputSchema.new({additionalProperties: false, properties: properties_for(uploads: false)})
      end

      def to_h = super.merge(description: description_value, inputSchema: advertised_input_schema.to_h)
    end

    def self.call(server_context:, content_base64: nil, content: nil, id: nil, library: nil,
      folder_id: nil, name: nil, content_type: nil, byte_size: nil, upload_id: nil, message: nil)
      authorize_write!(server_context)
      recover(server_context) do
        inline = !content_base64.nil? || !content.nil?
        if !uploads? && (upload_id.present? || (!inline && byte_size.present?))
          raise ArgumentError, no_uploads
        elsif upload_id.present?
          confirm(server_context, upload_id, message: message)
        elsif !content_base64.nil? && !content.nil?
          raise ArgumentError, "send content_base64 or content, not both"
        elsif content_base64.nil? && content.nil? && byte_size.present?
          mint(server_context, byte_size: byte_size.to_i, id: id,
            library: library, folder_id: folder_id, name: name, content_type: content_type, message: message)
        elsif !inline && uploads?
          raise ArgumentError, "send byte_size for a file on disk to get an upload URL, " \
            "or content_base64 (or a text file's content) for bytes already in your context (up to #{max_bytes} bytes)"
        elsif !inline
          raise ArgumentError, "send the file's bytes as content_base64, or a text file's text as content (up to #{max_bytes} bytes)"
        else
          bytes = content.nil? ? decode!(content_base64) : within_cap!(content.to_s.b)
          write(server_context, io: StringIO.new(bytes), byte_size: bytes.bytesize,
            id: id, library: library, folder_id: folder_id,
            name: name, content_type: content_type, message: message)
        end
      end
    end

    # Resolves and authorizes the target, then saves. Shared by the inline
    # write and the ticket's confirm, which differ only in where the bytes are.
    def self.write(server_context, id:, library:, folder_id:, name:, content_type:,
      byte_size:, io: nil, staged_key: nil, message: nil)
      bytes = {io: io, staged_key: staged_key}.compact
      if id.present?
        item = attachment_to_replace!(server_context, id, library)
        attachment = AttachmentManager.update!(
          item_id: item.id, name: name, byte_size: byte_size, content_type: content_type,
          **server_context.written_by(message: message), **bytes
        )
        text("Wrote #{attachment.byte_size} bytes to attachment #{attachment.id}: #{attachment.name}")
      else
        raise ArgumentError, "name is required when creating an attachment" if name.blank?

        folder = server_context.resolve_folder!(folder_id)
        target = writable_library!(server_context, library, into: folder)
        attachment = AttachmentManager.create!(
          library: target, folder: folder,
          name: name, byte_size: byte_size, content_type: content_type,
          **server_context.written_by(message: message), **bytes
        )
        server_context.audit.target = attachment
        text("Created attachment #{attachment.id}: #{attachment.name} (#{attachment.byte_size} bytes)")
      end
    rescue AttachmentManager::TooLargeError, FactorinLibrary::Storage::UploadError => e
      raise ArgumentError, e.message
    end
    private_class_method :write

    # The first half of a ticketed write. Authorizes everything the confirm
    # will do, so a ticket is only ever minted for a write that would succeed
    # today, and records the folder (or the item being replaced) as the audit
    # target — there is no new item yet to point at. Any declared size under
    # the library limit gets a ticket; see the class comment for why there is
    # no lower bound.
    # What abandoned tickets left under STAGING_PREFIX, removed at most once
    # a TICKET_TTL in each process: the scan reads every staged file, and a
    # ticket should not wait on it each time. Nothing younger than two TTLs
    # goes, so a ticket still open keeps its file.
    def self.prune_staging
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      return if @staging_pruned_at && now - @staging_pruned_at < TICKET_TTL.to_i

      @staging_pruned_at = now
      FactorinLibrary.storage.prune(prefix: FactorinLibrary::Storage.prefixed_key(STAGING_PREFIX), older_than: 2 * TICKET_TTL.to_i)
    end
    private_class_method :prune_staging

    def self.mint(server_context, byte_size:, id:, library:, folder_id:, name:, content_type:, message: nil)
      if id.present?
        item = attachment_to_replace!(server_context, id, library)
        target = item.library
      else
        raise ArgumentError, "name is required when creating an attachment" if name.blank?

        folder = server_context.resolve_folder!(folder_id)
        target = writable_library!(server_context, library, into: folder)
        server_context.audit.target = folder
      end
      # The ticket lets the bytes in before the manager asks, so ask now.
      RoleGuard.authorize!(target, id.present? ? :edit : :create, actor: server_context.current_user, record: id.present? ? item : folder)

      if byte_size > AttachmentManager.max_size
        raise ArgumentError, "a file of #{byte_size} bytes is over the #{AttachmentManager.max_size}-byte library limit"
      end

      # Twice the ticket's life: a file PUT before its ticket expired may be
      # confirmed until then, and never later.
      prune_staging
      key = FactorinLibrary::Storage.prefixed_key("#{STAGING_PREFIX}/#{target.id}/#{SecureRandom.uuid}")
      url = FactorinLibrary.storage.upload_url(key: key, expires_in: TICKET_TTL.to_i)
      raise ArgumentError, no_uploads unless url

      ticket = {
        "key" => key, "user_id" => server_context.current_user.id, "library_id" => target.id,
        "content_item_id" => item&.id, "folder_id" => folder&.id, "library" => library,
        "name" => name, "content_type" => content_type, "message" => message
      }
      text({
        upload_url: url,
        upload_id: verifier.generate(ticket, expires_in: TICKET_TTL, purpose: :mcp_attachment_upload),
        expires_in_seconds: TICKET_TTL.to_i,
        note: "PUT the file's bytes to upload_url (e.g. curl -T file \"$upload_url\"), then call " \
          "#{FactorinLibrary::Brand::MCP_TOOL_NAMESPACE}write_attachment with only this upload_id. The #{AttachmentManager.max_size}-byte limit is checked then."
      }.to_json)
    end
    private_class_method :mint

    # The second half. Re-resolves and re-authorizes from the ticket's ids
    # rather than trusting that nothing changed since the mint.
    # A message sent with the confirm wins over one sent with the ticket: it is
    # the later of the two, and the call that actually writes.
    def self.confirm(server_context, upload_id, message: nil)
      ticket = verifier.verified(upload_id, purpose: :mcp_attachment_upload)
      if ticket.nil? || ticket["user_id"] != server_context.current_user.id
        raise ArgumentError, "upload_id is not valid or has expired — ask for a new ticket"
      end

      write(server_context, staged_key: ticket["key"], byte_size: nil,
        id: ticket["content_item_id"], library: ticket["library"],
        folder_id: ticket["folder_id"], name: ticket["name"], content_type: ticket["content_type"],
        message: message.presence || ticket["message"])
    end
    private_class_method :confirm

    def self.attachment_to_replace!(server_context, id, library)
      item = server_context.find_content!(id)
      server_context.audit.target = item
      writable_library!(server_context, library, of: item)
      unless item.kind == "attachment"
        raise ArgumentError, "#{item.id} is a #{item.kind}, not an attachment — " \
          "use factorin_write to write text content"
      end
      item
    end
    private_class_method :attachment_to_replace!

    def self.verifier
      Rails.application.message_verifier(:mcp_attachment_upload)
    end
    private_class_method :verifier

    # Strict decoding: a base64 string the model truncated or wrapped badly
    # must fail loudly here rather than land in storage as a corrupt object.
    def self.decode!(content_base64)
      bytes = begin
        Base64.strict_decode64(content_base64.to_s)
      rescue ArgumentError
        raise ArgumentError, "content_base64 is not valid base64"
      end
      within_cap!(bytes)
    end
    private_class_method :decode!

    def self.within_cap!(bytes)
      if bytes.bytesize > max_bytes
        door = if uploads?
          "write it to disk and send byte_size instead to get an upload URL"
        else
          "this library's storage takes no upload by URL, so a file this large cannot be written through this tool"
        end
        raise ArgumentError, "attachment is #{bytes.bytesize} bytes, over the #{max_bytes}-byte tool-call limit. #{door.upcase_first}"
      end
      bytes
    end
    private_class_method :within_cap!
  end
end
