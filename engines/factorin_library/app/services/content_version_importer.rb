# frozen_string_literal: true

# Creates a new ContentVersion for an existing content item from a whole
# payload a caller supplies: the path a host's programmatic surfaces write a
# file through, where an editor would go through the kind's manager instead.
#
# The payload must match the full schema for the content item's kind (e.g. PromptSchemaV1).
# Deduplication via checksum: if the payload is identical to the current version, no new
# version is created and the existing version is returned.
#
# Author attribution:
# - Pass `user:`, the person the write is for, and `attribution:`, the host's
#   record of whatever else wrote it, passed down unread
#   (ContentVersion.attribution_columns)
#
# Source:
# - Defaults to "api"
# - "mcp" marks a model writing through somebody's own AI app: every write is
#   a version of its own, carrying the write's `message`, and it awaits
#   acceptance (ContentItemAcceptor)
class ContentVersionImporter
  class ImportError < StandardError; end

  SCHEMA_FOR_KIND = {
    "note" => NoteSchemaV1,
    "prompt" => PromptSchemaV1
  }.freeze

  # @param content_item [ContentItem] The content item to version
  # @param payload [Hash, #call] The complete new payload (must match the
  #   item's schema), or a callable that builds it from the file as it stands
  #   once the write holds it: a change worked out from the current payload
  #   (exact-text edits) is then worked out from the one it lands on, so two
  #   writers' changes to different lines both stand
  # @param user [User] The user responsible
  # @param attribution [Object, nil] The host's record of who else wrote it
  # @param source [String] A ContentVersion source (default "api")
  # @param base_version [Integer, nil] The version the writer read; a write
  #   over a newer one is refused (VersionGuard)
  # @return [ContentVersion] The created (or coalesced/identical) version
  def self.call(content_item:, payload:, user: nil, source: "api", attribution: nil, message: nil, base_version: nil)
    new(content_item: content_item, payload: payload, user: user, source: source,
      attribution: attribution, message: message, base_version: base_version).call
  end

  def initialize(content_item:, payload:, user: nil, source: "api", attribution: nil, message: nil, base_version: nil)
    @content_item = content_item
    @payload = payload
    @user = user
    @source = source
    @attribution = attribution
    @message = message
    @base_version = base_version
  end

  def call
    # The mirror rule, asked here rather than at the callers, because this is
    # where a host's programmatic write paths converge — none goes through
    # ContentItemManager::Base, which is where every other writer asks it.
    # The role likewise (RoleGuard).
    RoleGuard.authorize!(@content_item.library, :edit, actor: @user, record: @content_item)
    version = MirrorReadOnly.write(of: @content_item, user: @user, source: @source, attribution: @attribution,
      message: @message) { import! }

    # The index row describes the current version, so writing one has to
    # refresh it. An agent's write may change neither name nor path, but it
    # changes ai_status: the marker saying "an agent touched this, nobody has
    # confirmed it" would never appear without the refresh.
    @content_item.rebuild_index!
    LibraryChanges.item_changed(content_item: @content_item)

    version
  end

  private

  def import!
    MirrorReadOnly.assert_writable!(@content_item)

    schema = SCHEMA_FOR_KIND[@content_item.kind]
    raise ImportError, "Content item kind '#{@content_item.kind}' does not support API versioning" unless schema

    payload = validated(schema, @payload) unless @payload.respond_to?(:call)

    # coalesce_or_create! handles checksum-dedup (returns the current version
    # unchanged when identical), source coalescing, and copy-provenance carry.
    ContentItem.transaction do
      authorize_held!
      VersionGuard.hold!(@content_item, @base_version)
      # Built here, from a fresh read of the row the write now holds, when
      # the caller left the payload to be worked out from the current one.
      payload ||= validated(schema, @payload.call(ContentItem.find(@content_item.id)))
      ContentVersion.coalesce_or_create!(
        item: @content_item,
        payload: payload,
        schema_version: schema::VERSION,
        source: @source,
        user: @user,
        attribution: @attribution,
        message: @message
      )
    end
  end

  # Asked again of the row as the write holds it: the caller read the item
  # before this transaction, and a move into a folder the writer does not
  # reach, or into a mirror, may have landed since. So may an archive, which
  # leaves the version number as it was: a base version would still match.
  def authorize_held!
    held = VersionGuard.held.find(@content_item.id)
    raise ImportError, "#{held.name} has been removed. Nothing was saved." if held.is_archived?
    RoleGuard.authorize!(held.library, :edit, actor: @user, record: held)
    MirrorReadOnly.assert_writable!(held)
  end

  # An item has no license of its own — it inherits its folder's — so a
  # "license" key a caller sends is dropped before validation rather than
  # refused: an older client that still sends one keeps working, and the
  # version never carries it. ContentVersion.canonicalize_payload strips it
  # again for every other writer.
  def validated(schema, payload)
    payload = payload.except("license", :license) if payload.is_a?(Hash)

    begin
      schema.validate!(payload)
    rescue ArgumentError => e
      raise ImportError, "Payload validation failed: #{e.message}"
    end
    assert_readable_manifest!(payload)
    payload
  end

  # A skill's SKILL.md is a note to the schema, so the schema passes a
  # frontmatter block that will not parse — and a model writes YAML by hand,
  # where one apostrophe inside a single-quoted value is enough. Refused here
  # because this is where a model's writes land, and the refusal comes back to
  # it as text it can act on. The editor canonicalizes the manifest and so
  # refuses the same thing already; a drive that autosaves while a person is
  # still typing does not refuse, and a reader copes with a bad manifest
  # (SkillSchemaV1.parse_skill_md_safely).
  def assert_readable_manifest!(payload)
    return unless @content_item.name == SkillMd::FILENAME && @content_item.folder&.skill?

    SkillSchemaV1.parse_skill_md(payload["body"].to_s)
  rescue ArgumentError => e
    raise ImportError, "#{e.message}. Nothing was saved. " \
      "Write each frontmatter value on one line, or in double quotes with any \" inside escaped as \\\"."
  end
end
