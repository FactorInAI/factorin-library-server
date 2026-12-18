# frozen_string_literal: true

# The SKILL.md manifest as a value: the frontmatter and prose of one skill,
# read from a string and written back in the one canonical form the editor,
# git sync and the importers all agree on (YAML re-serialized, `name` first,
# body stripped, a single trailing newline). Pure Ruby — it knows nothing
# about folders or rows, which is what lets it be unit-tested without a skill
# folder and used on bytes that have not been stored yet.
#
# Two things about a manifest are decided elsewhere and only checked here: the
# skill's name is its folder's (pass `expected_name:` to have `valid?` say so),
# and a license set locally lives on the folder row, so the only `license:`
# a manifest carries is one a sync brought from upstream.
class SkillMd
  FILENAME = SkillSchemaV1::REQUIRED_FILE
  NAME_FORMAT = /\A[a-z0-9]+(-[a-z0-9]+)*\z/
  NAME_MAX_LENGTH = 64
  DESCRIPTION_MAX_LENGTH = 1024

  # Frontmatter keys the manifest owns; anything else in `extra_frontmatter`
  # passes through untouched (a sync's `license`, a publisher's `version`).
  OWNED_KEYS = %w[name label description license].freeze

  attr_reader :raw, :frontmatter, :body, :expected_name

  # Kebab-normalize a human label into a valid skill name (lowercase,
  # hyphen-separated, per the AgentSkills name format). "My Cool Skill" →
  # "my-cool-skill"; a label with no letters or digits comes back blank.
  def self.normalize_name(raw)
    raw.to_s.downcase
      .gsub(/[^a-z0-9]+/, "-")
      .gsub(/-{2,}/, "-")
      .delete_prefix("-")
      .delete_suffix("-")
  end

  # Compose a canonical manifest from its parts. `license` is written only when
  # present and not the "None" sentinel; owned keys in `extra_frontmatter` are
  # dropped in favor of the explicit arguments.
  def self.build(name:, description:, body:, license: nil, extra_frontmatter: {})
    fm = (extra_frontmatter || {}).reject { |k, _| OWNED_KEYS.include?(k.to_s) }
    fm["description"] = description
    fm["license"] = license if license.present? && license != "None"
    ordered = {"name" => name}.merge(fm)
    # Mirror ContentVersion.normalize_trailing_newline, which rstrips and
    # appends a single newline on every save: canonicalizing already-persisted
    # content is then a true no-op.
    "#{"#{ordered.to_yaml}---\n#{body}".rstrip}\n"
  end

  # Re-serialize a raw manifest into the canonical form `build` produces, so
  # the first local edit of synced or uploaded content diffs only against real
  # changes rather than reformatting noise.
  #
  # `name:` overrides the frontmatter name (the editor forces it to the folder
  # name); when omitted the existing one is kept. `fallback_license:` is used
  # only when the frontmatter declares no license of its own — it lets a git
  # sync carry an admin-set license forward while an upstream declaration
  # always wins. Raises ArgumentError on malformed input so callers can fall
  # back to the raw bytes.
  def self.canonicalize(skill_md, name: nil, fallback_license: nil)
    new(skill_md).canonical_body(name: name, fallback_license: fallback_license)
  end

  def initialize(raw, expected_name: nil)
    @raw = raw.to_s
    @expected_name = expected_name
    parsed = SkillSchemaV1.parse_skill_md(@raw)
    @frontmatter = parsed[:frontmatter]
    @body = parsed[:body]
  end

  def name = frontmatter["name"]

  def description = frontmatter["description"]

  def license = frontmatter["license"]

  # Whether the manifest carries a YAML frontmatter block at all.
  def frontmatter? = frontmatter.present?

  def canonical_body(name: nil, fallback_license: nil)
    self.class.build(
      name: name.presence || self.name,
      description: description,
      body: body,
      license: license.presence || fallback_license,
      extra_frontmatter: frontmatter
    )
  end

  def valid?
    errors.empty?
  end

  # Everything wrong with the manifest, in the words a form can show. Computed
  # once; a SkillMd is immutable.
  def errors
    @errors ||= [].tap do |list|
      list << "#{FILENAME} must start with YAML frontmatter" unless frontmatter?
      list << "#{FILENAME} frontmatter must contain 'name'" if name.blank?
      list << "#{FILENAME} frontmatter must contain 'description'" if description.blank?
      if description.to_s.length > DESCRIPTION_MAX_LENGTH
        list << "Description must be #{DESCRIPTION_MAX_LENGTH} characters or fewer"
      end
      if name.present? && !name.to_s.match?(NAME_FORMAT)
        list << "#{FILENAME} name must be lowercase kebab-case (got: '#{name}')"
      end
      if expected_name && name.present? && name != expected_name
        list << "#{FILENAME} name '#{name}' does not match the skill folder '#{expected_name}'"
      end
    end
  end
end
