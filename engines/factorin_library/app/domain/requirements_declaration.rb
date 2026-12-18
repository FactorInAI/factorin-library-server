# frozen_string_literal: true

# The portable requirement declaration a prompt or SKILL.md carries in its
# frontmatter: a JSON object stored as a YAML string under
# `metadata.com.factorin.requirements`.
#
#   metadata:
#     com.factorin.requirements: |
#       {"version": 1,
#        "integrations": [{"catalog": "https://factorin.com/integrations/gmail"}],
#        "skills": [{"path": "../normalize-mail/SKILL.md"}]}
#
# This is the one parser, used by every indexer and importer. It works on the
# text alone: it never touches a table and never dereferences a URI. Matching
# an integration
# reference to an integration is the host's step
# (FactorinLibrary.config.resolve_integration).
#
#   declaration = RequirementsDeclaration.from_frontmatter(frontmatter, skill: false)
#   declaration.status       # => :absent | :valid | :invalid
#   declaration.errors       # => ["skills[0] path is absolute"]
#   declaration.problems     # => [Problem(key: "skills:{\"path\":\"/x/SKILL.md\"}", …)]
#   declaration.integrations # => [{"catalog" => "https://…"}]
#   declaration.skill_paths  # => ["../normalize-mail/SKILL.md"]
#
# Two readings of one file. `status` and `errors` are the strict verdict a
# linter wants: any problem makes the file invalid. The host reads it leniently: the entries that are well formed are
# used, and each one that is not is a Problem, ignored and reported, with a
# `key` that names it for removal (#rewrite). Only an unreadable declaration
# (not JSON, not an object, another version, a repeated key) yields nothing.
#
# A prompt declares integrations and skills; a SKILL.md declares integrations
# and reference_for, never another skill. Skill paths are checked for shape
# here (relative, forward slashes, naming a SKILL.md). Whether one stays
# inside the package root depends on where the declaring file is, which
# SkillPath decides.
class RequirementsDeclaration
  KEY = "com.factorin.requirements"
  VERSION = 1
  FIELDS = %w[version integrations skills reference_for].freeze
  LOCATORS = %w[catalog api mcp].freeze
  SKILL_FILENAME = "SKILL.md"
  # The key of a Problem that is the whole declaration.
  WHOLE = "declaration"

  # What the host ignored. `field` is nil for the whole declaration, `entry`
  # nil for a whole field; `key` is what #rewrite's `remove:` takes.
  Problem = Data.define(:key, :field, :entry, :reason) do
    def self.key_for(field, entry = nil) = entry.nil? ? "field:#{field}" : "#{field}:#{JSON.generate(entry)}"

    def label
      return "The requirement declaration" if field.nil?
      return field if entry.nil?

      return JSON.generate(entry) unless entry.is_a?(Hash) && entry.size == 1 && entry.values.first.is_a?(String)

      locator, value = entry.first
      (locator == "path") ? value : "#{locator} #{value}"
    end
  end

  attr_reader :status, :errors, :problems, :raw, :integrations, :skills, :reference_for

  # A frontmatter hash in, a declaration out. `skill:` says whether the file
  # is a SKILL.md, the only file `reference_for` is allowed in.
  def self.from_frontmatter(frontmatter, skill: false)
    metadata = frontmatter.to_h["metadata"] if frontmatter.respond_to?(:to_h)
    return absent unless metadata.is_a?(Hash) && metadata.key?(KEY)

    parse(metadata[KEY], skill: skill)
  end

  def self.absent = new(status: :absent, raw: nil)

  def self.parse(raw, skill: false)
    parsed = raw.is_a?(String) ? JSON.parse(raw, object_class: DuplicateKeyCheck) : raw
    return unreadable(raw, "is not an object") unless parsed.is_a?(Hash)
    unless parsed["version"] == VERSION && parsed["version"].is_a?(Integer)
      return unreadable(raw, "is version #{parsed["version"].inspect}, not #{VERSION}")
    end

    Reading.new(plain(parsed), skill: skill).declaration(raw)
  rescue JSON::ParserError => e
    unreadable(raw, "is not JSON (#{e.message.lines.first&.strip})")
  rescue DuplicateKeyCheck::Duplicate => e
    unreadable(raw, "repeats the key #{e.message.inspect}")
  end

  def self.unreadable(raw, reason)
    new(status: :invalid, raw: raw, errors: [reason], problems: [Problem.new(WHOLE, nil, nil, reason)])
  end

  # Build a v1 declaration from its parts, in the canonical form every editor
  # writes. Empty lists are left out, and repeats are dropped: rewriting two
  # spellings of one path (`./x/SKILL.md`, `x/SKILL.md`) makes them equal.
  def self.build(integrations: [], skills: [], reference_for: [])
    generate("integrations" => integrations.map { |ref| ref.to_h.transform_keys(&:to_s) },
      "skills" => skills.map { |path| {"path" => path} },
      "reference_for" => reference_for.map { |ref| ref.to_h.transform_keys(&:to_s) })
  end

  # Canonical text for `fields`, version first, empty lists left out.
  def self.generate(fields)
    object = {"version" => VERSION}
    fields.each do |field, value|
      next if value.is_a?(Array) && value.empty?

      object[field] = value.is_a?(Array) ? value.uniq : value
    end
    "#{JSON.pretty_generate(object)}\n"
  end

  # Frontmatter with this declaration's text in place of the old one (or with
  # none, when `text` is nil and nothing else is in metadata).
  def self.write_into(frontmatter, text)
    fm = frontmatter.to_h.deep_dup
    metadata = fm["metadata"].is_a?(Hash) ? fm["metadata"] : {}
    if text
      metadata[KEY] = text
    else
      metadata.delete(KEY)
    end
    if metadata.empty?
      fm.delete("metadata")
    else
      fm["metadata"] = metadata
    end
    fm
  end

  def self.https_uri?(value)
    return false unless value.is_a?(String)

    uri = URI.parse(value)
    uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    false
  end

  def self.plain(value)
    case value
    when Hash then value.to_h { |k, v| [k.to_s, plain(v)] }
    when Array then value.map { |v| plain(v) }
    else value
    end
  end

  private_class_method :unreadable, :plain

  # One pass over a readable object: the well-formed entries of each field it
  # allows, and a Problem for everything else.
  class Reading
    def initialize(object, skill:)
      @object = object
      @skill = skill
      @errors = []
      @problems = []
      @fields = {}
    end

    def declaration(raw)
      extra = @object.keys - FIELDS
      @errors << "has unsupported fields #{extra.join(", ")}" if extra.any?
      extra.each { |field| problem(field, nil, "not currently a supported field") }
      read_field("integrations") { |ref| integration_problem(ref) }
      read_field("reference_for", allowed: @skill, refusal: "not allowed except in SKILL.md") { |ref| integration_problem(ref) }
      read_field("skills", allowed: !@skill, refusal: "not allowed except in prompts") { |ref| skill_problem(ref) }

      RequirementsDeclaration.new(status: @errors.any? ? :invalid : :valid, raw: raw, object: @object,
        errors: @errors, problems: @problems, **@fields.transform_keys(&:to_sym))
    end

    private

    def read_field(field, allowed: true, refusal: nil)
      return unless @object.key?(field)

      refs = @object[field]
      return refuse(field, refusal) unless allowed
      return refuse(field, "is not a list") unless refs.is_a?(Array)

      @errors << "#{field} repeats #{(field == "skills") ? "a path" : "a reference"}" if refs.uniq.size != refs.size
      @fields[field] = refs.each_with_index.filter_map do |ref, index|
        reason = yield(ref)
        next ref unless reason

        @errors << "#{field}[#{index}] #{reason}"
        problem(field, ref, reason)
        nil
      end.uniq
    end

    def refuse(field, reason)
      @errors << "#{field} #{reason}"
      problem(field, nil, reason)
    end

    def problem(field, entry, reason)
      key = Problem.key_for(field, entry)
      @problems << Problem.new(key, field, entry, reason) unless @problems.any? { |p| p.key == key }
    end

    def integration_problem(ref)
      return "is not an object" unless ref.is_a?(Hash)
      return "must have exactly one locator (#{LOCATORS.join(", ")})" unless ref.size == 1

      locator, value = ref.first
      return "has an unknown locator #{locator.inspect}" unless LOCATORS.include?(locator)
      return "#{locator} is not an absolute HTTPS URI" unless RequirementsDeclaration.https_uri?(value)
      nil
    end

    def skill_problem(ref)
      return "is not an object" unless ref.is_a?(Hash)
      return "must have exactly one field, path" unless ref.keys == ["path"]

      path = ref["path"]
      return "path is not a string" unless path.is_a?(String) && path.present?
      return "path is absolute" if path.start_with?("/") || path.match?(/\A[a-zA-Z]:/)
      return "path uses backslashes" if path.include?("\\")
      return "path does not name a #{SKILL_FILENAME}" unless path.split("/").last == SKILL_FILENAME
      return "path has an empty segment" if path.split("/", -1).any?(&:empty?)
      return "path has a . segment" if path.split("/").include?(".")
      nil
    end
  end

  def initialize(status:, raw:, object: nil, errors: [], problems: [], integrations: [], skills: [], reference_for: [])
    @status = status
    @raw = raw
    @object = object
    @errors = errors
    @problems = problems
    @integrations = integrations
    @skills = skills
    @reference_for = reference_for
  end

  def absent? = status == :absent
  def valid? = status == :valid
  def invalid? = status == :invalid

  # Nothing in it can be read: no entry is used, and the file's requirements
  # are unknown.
  def unreadable? = problems.any? { |problem| problem.key == WHOLE }

  def skill_paths = skills.map { |ref| ref["path"] }

  # The catalog_ref URIs among the integration references, in order.
  def catalog_refs = integrations.filter_map { |ref| ref["catalog"] }

  def reference_for_catalog_refs = reference_for.filter_map { |ref| ref["catalog"] }

  # Integration references that name no catalog URI (api, mcp).
  def non_catalog_integrations = integrations.reject { |ref| ref.key?("catalog") }

  # This declaration's text with the well-formed integrations or skill paths
  # replaced (nil leaves a field as it is) and the entries or fields `remove`
  # names (Problem#key, or Problem.key_for an entry) taken out. What the host
  # ignored stays as the author wrote it until it is removed: nothing is lost
  # by a save that did not ask for it. An unreadable declaration is replaced
  # only when `remove` names it.
  def rewrite(integrations: nil, skills: nil, remove: [])
    remove = remove.to_a
    return self.class.build(integrations: integrations.to_a, skills: skills.to_a) if unreadable? && remove.include?(WHOLE)
    raise ArgumentError, "an unreadable declaration is replaced, not rewritten" if unreadable?

    fields = (@object || {}).except("version").reject { |field, _| remove.include?(Problem.key_for(field)) }
    replace(fields, "integrations", self.integrations, integrations, remove)
    replace(fields, "skills", self.skills, skills&.map { |path| {"path" => path} }, remove)
    self.class.generate(fields)
  end

  private

  # A field's entries in the author's order: ignored ones stay where they
  # are, the well-formed ones' places are filled in turn by `with` (the ones
  # it has, when nil), and whatever is left of `with` follows. Entries
  # `remove` names go. A field that is not a list is replaced by `with`,
  # since nothing in it was usable.
  def replace(fields, field, current, with, remove)
    return unless fields.key?(field) || with.present?
    return if !fields[field].nil? && !fields[field].is_a?(Array) && with.nil?

    queue = (with || current).dup
    raw = fields[field].is_a?(Array) ? fields[field] : []
    entries = raw.filter_map { |entry| current.include?(entry) ? queue.shift : entry } + queue
    fields[field] = entries.reject { |entry| remove.include?(Problem.key_for(field, entry)) }
  end

  # A JSON object class that refuses a repeated key, which JSON.parse would
  # otherwise resolve silently by keeping the last.
  class DuplicateKeyCheck < Hash
    class Duplicate < StandardError; end

    def []=(key, value)
      raise Duplicate, key if key?(key)

      super
    end
  end
end
