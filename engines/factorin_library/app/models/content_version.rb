class ContentVersion < ApplicationRecord
  include VersionSourceLabel

  belongs_to :content_item
  belongs_to :user, optional: true
  belongs_to :origin_content_item, class_name: "ContentItem", optional: true
  belongs_to :origin_content_version, class_name: "ContentVersion", optional: true
  belongs_to :rollback_content_version, class_name: "ContentVersion", optional: true
  # A version records who wrote it (user) and the surface it came through
  # (source). Anything a host knows about the writer beyond that is the host's:
  # the write paths carry it as `attribution`, a value they pass down unread,
  # and a host that records it prepends to attribution_columns and
  # same_attribution? through the :content_version load hook. A host with
  # nothing to add passes none.

  # The surface a version came through. "run" and "mcp" are the same channel
  # told apart by who held the credential: work the host runs on a person's
  # behalf, and a person's own MCP client. "api" is the public REST API.
  SOURCES = %w[system git upload editor api copy_sync rollback drive run mcp].freeze

  # The largest payload one version keeps, as JSON
  # (FactorinLibrary.config.version_max_bytes): a payload is read whole on
  # every render, so this is about what belongs in a row, not in a library.
  def self.max_size = FactorinLibrary.config.version_max_bytes

  # How long a version stays open to the next write from the same source and
  # author, which then folds into it rather than appending a new one (see
  # coalesce_or_create!). The window slides: a fold restamps created_at, so it
  # is measured from the last write, not the first.
  COALESCE_WINDOW = 5.minutes

  # The sources whose writes coalesce, and the window each one gets. A source
  # absent here never coalesces.
  #
  # "drive" folds a synced drive's autosaves into one version per sitting: a
  # drive client saves as a person types, keystrokes have no boundary of their
  # own, and time is the best proxy for "one change". It needs the window,
  # because without it a write a day later folds into the version from the day
  # before and history never moves past v1. "run" has no window because the
  # work the host runs is the boundary — its writes to an item are one version
  # however long it takes, and the next piece of work writes a version of its
  # own (the attribution check in coalesces_into?).
  #
  # "mcp" is deliberately absent. A tool call from somebody's own AI app is a
  # deliberate, complete change, closer to a commit than to a keystroke, so
  # each one is its own version: rolling back undoes exactly that write, and a
  # write's version number is distinct from the one before it. A burst of
  # small writes is folded where it is shown, not where it is stored.
  COALESCE_WINDOWS = {
    "drive" => COALESCE_WINDOW,
    "run" => nil
  }.freeze

  # What a writer may say about one write, shown beside it in the history. A
  # folded version can hold more, one line per write it folded.
  MESSAGE_MAX_LENGTH = 500
  COALESCED_SOURCES = COALESCE_WINDOWS.keys.freeze

  # ── Acceptance ────────────────────────────────────────────────────────────
  #
  # A model's edit lands immediately; what keeps that safe is that it stays
  # marked until somebody says otherwise, and can be undone at one click.
  # Acceptance is not a gate — nothing waits on it, and the bytes are already
  # in the file. It is a *status*: has a person looked at what the AI did.
  #
  # Written by a model rather than by a person. Somebody's own MCP client
  # stamps "mcp", and that is the AI writing into somebody's library, which is
  # what the mark exists for. A host whose own writers are models (work it runs
  # on a person's behalf) prepends to this through the :content_version hook.
  #
  # "api" is deliberately out: that is a person's own token driving their own
  # automation, which is them, not a model.
  def authored_by_ai?
    source == "mcp"
  end

  # Whether the version must name the person who wrote it. Everything but the
  # system's own writes and the sync does; a host whose attribution names a
  # writer of its own prepends to this.
  def requires_user?
    source.present? && source != "system" && source != "git"
  end

  def accepted? = accepted_at.present?

  # When this version was written: the time it states (WrittenAt), else the
  # time it was saved here.
  def written_on = written_at || created_at

  # The state the file browser draws, and the only thing that needs an answer
  # from a person: a model wrote this and nobody has confirmed it. Rollback
  # needs no special case — it appends a version of its own, sourced
  # "rollback", so the answer becomes false without anything being cleared.
  #
  # An attachment is never awaiting: a file an MCP client uploaded was
  # placed by AI, not written by it, and there is no text to review or diff, so
  # it gets neither the mark nor the Accept flow. Version history still records
  # where it came from.
  def awaiting_acceptance? = authored_by_ai? && !accepted? && content_item.kind != "attachment"

  # update_columns to bypass the append-only guard, and the least invasive of
  # the reasons to: this records something about the version rather than
  # changing it. The bytes, the checksum and the version number are untouched
  # — what changes is that a person has now looked at them.
  def accept!(user: nil)
    return self if accepted?
    update_columns(accepted_at: Time.current, accepted_by_user_id: user&.id)
    self
  end

  # The versions a history lists, on a page or to a model: every write that
  # said what surface it came through.
  scope :in_history, -> { where.not(source: nil) }

  # What a host knows about who wrote this version beyond the user and the
  # source, as a history hands it to a model: nothing in the core. A host
  # that attributes a version (attribution_columns) prepends to this.
  def attribution_details = {}

  # What a history's rows read besides the version, loaded with them on a
  # page and for a model alike. A host whose label or attribution reads more
  # (attribution_columns) adds it by prepending to this.
  def self.history_preloads = [:user]

  # A hunk's header in the stored unified diff, with the lines it covers on
  # each side.
  HUNK_HEADER = /\A@@ -\d+(?:,(\d+))? \+\d+(?:,(\d+))? @@/

  # The size of the change this version made, as the lines its stored diff
  # adds and removes. nil until the diff is computed
  # (ComputeContentVersionDiffJob), and for a version that changed no text.
  #
  # Counted inside the hunks, by the lengths each header gives: a file's
  # "---" and "+++" lines sit between hunks and are skipped there, and a
  # changed line whose own text starts with "++" or "--" (a thematic break
  # removed) is inside one and counts.
  def change_size
    return nil if diff.blank?

    added = removed = before_left = after_left = 0
    diff.each_line do |line|
      if before_left <= 0 && after_left <= 0
        header = HUNK_HEADER.match(line) or next
        before_left = (header[1] || 1).to_i
        after_left = (header[2] || 1).to_i
        next
      end

      case line[0]
      when "+"
        added += 1
        after_left -= 1
      when "-"
        removed += 1
        before_left -= 1
      when "\\" then nil
      else
        before_left -= 1
        after_left -= 1
      end
    end
    {added: added, removed: removed}
  end

  validates :version_number, presence: true, uniqueness: {scope: :content_item_id}
  validates :payload, :schema_version, presence: true
  validates :source, inclusion: {in: SOURCES}, allow_nil: true
  validates :user_id, presence: true, if: :requires_user?
  validates :rollback_content_version_id, presence: true, if: -> { source == "rollback" }
  validates :message, length: {maximum: MESSAGE_MAX_LENGTH}

  validate :payload_within_size_limit

  before_validation :canonicalize_payload
  before_validation :set_checksum

  # NOTE: update_columns is used intentionally in four places to bypass this guard:
  #   1. ComputeContentVersionDiffJob — writes the async-computed diff back
  #   2. coalesce_or_create! — folds rapid writes by one source and author into a single version
  #   3. replace_payload! — folds an out-of-band metadata edit into the current version
  #   4. accept! — stamps who accepted an AI's write, and when. The only one of
  #      these that changes nothing about the version itself.
  #   5. WrittenAt.project! — records when the version says it was written,
  #      read from its own frontmatter, which changes nothing it holds.
  before_update :prevent_update

  after_commit :enqueue_diff_computation, on: :create
  after_commit :enqueue_skill_version, on: :create
  after_destroy_commit :delete_stored_bytes

  # Creates a new version, or for a COALESCED_SOURCES write that follows a same-
  # source version by the same author, updates that version in place so rapid
  # saves don't flood version history. "drive" coalesces only within
  # COALESCE_WINDOW of the last write; "run" has no window, and the host's
  # attribution bounds it instead. The author is the user and the attribution
  # together: a write the host attributes to another writer gets a version of
  # its own, so the work is credited to whoever did it and is reviewed afresh.
  # The stored diff is cleared and recomputed so it always reflects the full
  # accumulated change from the preceding non-coalesced version. Returns the
  # current version unchanged when the payload is identical (checksum match).
  #
  # Copy provenance (origin_content_item_id + origin_content_version_id +
  # origin_version_number) is carried forward from the preceding version so a
  # copied-and-then-edited item never loses its link to the origin it was synced
  # from. A coalesced (in-place) update leaves those columns untouched, which has
  # the same effect.
  #
  # A message on a write that folds is added to the version's own, one per
  # line, so a folded version still says everything each of its writes said.
  #
  # `attribution` is the host's, passed down unread (attribution_columns).
  #
  # `coalesce: false` never folds: the write is a version of its own.
  #
  # `written_at` is when the bytes were written, where the writer knows it
  # (WrittenAt); a fold takes it too, since its bytes are the new ones, and
  # where the writer knows nothing a fold is dated by WrittenAt.fold_date.
  def self.coalesce_or_create!(item:, payload:, schema_version:, source:, user:, attribution: nil,
    message: nil, coalesce: true, written_at: nil)
    # The coalescing branch below writes via update_columns, which skips the
    # before_validation :canonicalize_payload callback. Canonicalize up front so
    # both the no-op checksum comparison and the in-place write use the same
    # canonical body the create! path would have stored. This also means a
    # payload that differs from the current version only by trailing whitespace
    # dedupes away instead of appending a version with no visible change.
    payload = canonicalize_payload(item, payload)
    proposed_checksum = calculate_checksum(payload)
    last = item.current_version
    return last if proposed_checksum == last&.checksum

    if coalesce && coalesces_into?(last, source, user: user, attribution: attribution)
      now = Time.current
      written_at ||= WrittenAt.fold_date(item, last, payload, now)
      last.update_columns(**payload_columns(item, payload, checksum: proposed_checksum),
        diff: nil, created_at: now, written_at: written_at, message: folded_message(last.message, message))
      ComputeContentVersionDiffJob.perform_later(last.id)
      last
    else
      create!(
        content_item: item,
        version_number: item.next_version_number,
        payload: payload,
        schema_version: schema_version,
        source: source,
        user: user,
        message: message,
        written_at: written_at,
        **attribution_columns(attribution),
        **carried_origin(last)
      )
    end
  end

  # The fold's message: what the version said, then what this write says, one
  # per line. Never cut: MESSAGE_MAX_LENGTH bounds each write's message where
  # it arrives — the tools' `message` schema carries it as maxLength, which the
  # MCP server enforces before a tool runs — and this path's update_columns
  # skips the validation that checks it on create.
  def self.folded_message(existing, added)
    return existing if added.blank?

    [existing.presence, added].compact.join("\n")
  end

  # Whether a write of `source` should fold into the preceding version `last`
  # rather than append a new one. Requires a predecessor of the same source
  # and the same author, written within that source's COALESCE_WINDOWS entry
  # when it has one.
  #
  # The author check is what keeps one writer's work out of another's. The
  # fold writes payload and diff in place and leaves the user, the host's
  # attribution and the acceptance stamp alone, so folding across authors
  # would credit the later write to the earlier writer and land it inside an
  # already-accepted version unreviewed.
  #
  # An accepted version never folds, whoever wrote it: the author check alone
  # lets one person's next write fold into the version they were just shown.
  # Accepting means "I have seen this version"; the moment new bytes arrive it
  # is a different version.
  def self.coalesces_into?(last, source, user:, attribution: nil)
    return false unless last && COALESCED_SOURCES.include?(source) && last.source == source
    return false unless last.user_id == user&.id && same_attribution?(last, attribution)
    return false if last.accepted?
    window = COALESCE_WINDOWS[source]
    window.nil? || last.created_at > window.ago
  end

  # Copy-provenance columns to carry forward onto a new version, derived from the
  # preceding version. Gated on origin_content_item_id so only genuine copy
  # lineage propagates — rollback versions reuse no origin columns (they record
  # provenance in rollback_content_version_id/rollback_version_number), so this
  # never mistakes a rollback for copy provenance.
  def self.carried_origin(previous)
    return {} unless previous&.origin_content_item_id

    {
      origin_content_item_id: previous.origin_content_item_id,
      origin_content_version_id: previous.origin_content_version_id,
      origin_version_number: previous.origin_version_number
    }
  end

  # Replace this version's payload in place, without creating a new version or
  # bumping the version number. Recomputes the checksum and serialized cache and
  # applies the same canonicalization (trailing-newline normalization) as a
  # normal save, so an out-of-band edit can never store a body the create! path
  # would have cleaned.
  #
  # Uses update_columns to bypass the append-only guard (see prevent_update).
  def replace_payload!(new_payload)
    self.payload = new_payload
    self.class.canonicalize_payload(content_item, payload)
    update_columns(**self.class.payload_columns(content_item, payload))
  end

  # The schemas in a prompt's payload whose properties keep the order they
  # were written in: the order the inputs and outputs are shown in.
  ORDERED_SCHEMAS = %w[input_schema output_schema].freeze

  # Calculate deterministic checksum from payload
  # Sorts hash keys to ensure consistent serialization, except the order of a
  # prompt schema's properties, which is content: moving an input up is an
  # edit, not a no-op save. The payload column is json, so that order is the
  # one the version was written with and comes back the same on every read.
  def self.calculate_checksum(payload)
    # Sort keys recursively for nested hashes
    sorted_payload = sort_hash_keys(payload)
    if sorted_payload.is_a?(Hash)
      ORDERED_SCHEMAS.each do |key|
        sorted_payload[key] = sort_schema_keys(payload[key]) if payload[key].is_a?(Hash)
      end
    end
    Digest::SHA256.hexdigest(sorted_payload.to_json)
  end

  private

  def payload_within_size_limit
    return if payload.blank?
    max_size = self.class.max_size
    max_mb = max_size / (1024 * 1024)
    errors.add(:base, "content exceeds the #{max_mb} MB size limit") if payload.to_json.bytesize > max_size
  end

  def canonicalize_payload
    self.class.canonicalize_payload(content_item, payload)
  end

  def set_checksum
    self.checksum ||= self.class.calculate_checksum(payload)
  end

  # An attachment version's bytes are an object in storage, and a destroyed
  # version (its item hard-deleted by a mirror prune or a kind change on sync)
  # would otherwise leave them behind for nothing to name. A rollback version shares its key with the version it
  # restored, so the object goes only once no version names it, and only from
  # this host's own store (FactorinLibrary::Storage::Base#holds?).
  def delete_stored_bytes
    pointer = payload&.dig("file")
    key = pointer&.dig("key")
    return if key.blank?
    return unless FactorinLibrary.storage.holds?(pointer)
    return if self.class.where("payload -> 'file' ->> 'key' = ?", key).exists?

    FactorinLibrary.storage.delete(key: key)
  end

  def enqueue_diff_computation
    ComputeContentVersionDiffJob.perform_later(id)
  end

  # A file inside a skill changed, so the skill did. The sync ("git") records
  # its own versions synchronously with the commit; everything else goes
  # through the job, which coalesces on the tree checksum.
  def enqueue_skill_version
    return if source == "git"

    skill = content_item&.folder&.enclosing_skill
    return unless skill

    RecordSkillVersionJob.perform_later(skill.id, source: source, user_id: user_id)
  end

  def prevent_update
    raise ActiveRecord::ReadOnlyRecord, "ContentVersion is append-only"
  end

  class << self
    # The single place an incoming payload is put into canonical form before its
    # checksum is taken. Both entry points call it: the before_validation
    # callback and coalesce_or_create!, whose update_columns branch bypasses
    # callbacks. Mutates and returns payload.
    #
    # Every ContentVersion ever created, whatever surface wrote it, funnels
    # through here, so canonicalization is defined once rather than
    # re-implemented per write path, and it runs for every source: canonical
    # form is a property of what content *is*, not how it arrived.
    #
    # It is also where the license rule is enforced for every writer at once:
    # a content item carries no license of its own (it inherits its folder's,
    # ContentItem#effective_license), so a "license" key never reaches a
    # stored payload — whether it came from a person, a tool, a rollback
    # to a version written before the rule, or a seeded copy.
    def canonicalize_payload(content_item, payload)
      drop_license(payload)
      normalize_trailing_newline(content_item, payload)
    end

    def drop_license(payload)
      return payload unless payload.is_a?(Hash)
      payload.delete("license")
      payload.delete(:license)
      payload
    end

    # Canonicalize body-like payload fields to end in exactly one "\n" (no trailing
    # blank lines) for the given content item kind. Mutates and returns payload.
    def normalize_trailing_newline(content_item, payload)
      return payload unless payload.is_a?(Hash)
      case content_item&.kind
      when "prompt", "note"
        body = payload["body"]
        payload["body"] = "#{body.to_s.rstrip}\n" if body.is_a?(String)
      end
      payload
    end

    # The columns a payload decides, for the two writes that replace a
    # version's payload in place (the fold in coalesce_or_create! and
    # replace_payload!), which skip the callbacks create! runs. A host that
    # stores more about a payload prepends to this and merges its own.
    def payload_columns(_content_item, payload, checksum: calculate_checksum(payload))
      {payload: payload, checksum: checksum}
    end

    # The columns a new version takes from the host's attribution of its
    # writer. The core records none: a host that does prepends to this.
    def attribution_columns(_attribution) = {}

    # Whether `version` was written under `attribution`, which a write must be
    # to fold into it (coalesces_into?). The core attributes nothing beyond
    # the user, so every version is.
    def same_attribution?(_version, _attribution) = true

    private

    # Like sort_hash_keys, but every `properties` map in the schema, however
    # deeply nested (an object property, an array's items, a definition),
    # keeps its order: the order of a nested object's fields is content too.
    def sort_schema_keys(obj)
      case obj
      when Hash
        obj.keys.sort.each_with_object({}) do |key, result|
          value = obj[key]
          result[key] = if key == "properties" && value.is_a?(Hash)
            value.to_h { |name, property| [name, sort_schema_keys(property)] }
          else
            sort_schema_keys(value)
          end
        end
      when Array
        obj.map { |item| sort_schema_keys(item) }
      else
        obj
      end
    end

    def sort_hash_keys(obj)
      case obj
      when Hash
        obj.keys.sort.each_with_object({}) do |key, result|
          result[key] = sort_hash_keys(obj[key])
        end
      when Array
        obj.map { |item| sort_hash_keys(item) }
      else
        obj
      end
    end
  end

  # Host additions.
  ActiveSupport.run_load_hooks(:content_version, self)
end
