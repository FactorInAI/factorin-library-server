class SkillSchemaV1
  VERSION = "agent-skills@1"

  REQUIRED_FILE = "SKILL.md"

  # Validate payload shape matches the storage contract for folder_tree skills
  def self.validate!(payload)
    raise ArgumentError, "Payload must be a Hash" unless payload.is_a?(Hash)
    raise ArgumentError, "Missing tree" unless payload["tree"].is_a?(Hash)
    raise ArgumentError, "Missing spec_version" unless payload["spec_version"].present?

    tree = payload["tree"]
    validate_tree!(tree)
    validate_skill_md!(tree[REQUIRED_FILE])

    true
  end

  # Parse the SKILL.md file and extract frontmatter
  def self.parse_skill_md(content)
    raise ArgumentError, "SKILL.md content must be a string" unless content.is_a?(String)

    frontmatter, body = extract_frontmatter(content)
    {
      frontmatter: frontmatter,
      body: body
    }
  end

  # The same, for a reader that has to show the skill whatever its manifest
  # says. Never raises: a frontmatter block that will not parse reads as no
  # frontmatter, the prose below it is still the body, and `error` says why.
  # A write is where a bad manifest gets refused; a read that raises only
  # turns a skill someone could have repaired into a page nobody can open.
  def self.parse_skill_md_safely(content)
    parse_skill_md(content.to_s).merge(error: nil)
  rescue ArgumentError => e
    match = content.to_s.match(/\A---\s*\n.*?\n---\s*\n?(.*)\z/m)
    {frontmatter: {}, body: (match ? match[1] : content).to_s.strip, error: e.message}
  end

  # Validate and extract the name from SKILL.md frontmatter
  def self.extract_name(content)
    parsed = parse_skill_md(content)
    frontmatter = parsed[:frontmatter]

    raise ArgumentError, "SKILL.md must contain frontmatter with 'name'" unless frontmatter["name"].present?
    raise ArgumentError, "SKILL.md must contain frontmatter with 'description'" unless frontmatter["description"].present?

    name = frontmatter["name"]
    validate_name_format!(name)

    name
  end

  class << self
    private

    def validate_tree!(tree)
      raise ArgumentError, "Missing required file: #{REQUIRED_FILE}" unless tree.key?(REQUIRED_FILE)

      # Validate tree structure: keys ending in / are directories, values are strings or nested hashes
      tree.each do |key, value|
        if key.end_with?("/")
          # Directory
          raise ArgumentError, "Directory '#{key}' must contain a Hash, got #{value.class}" unless value.is_a?(Hash)
          validate_directory!(key, value)
        else
          # File
          raise ArgumentError, "File '#{key}' must contain a String, got #{value.class}" unless value.is_a?(String)
        end
      end
    end

    def validate_directory!(path, contents)
      contents.each do |key, value|
        full_path = "#{path}#{key}"
        if key.end_with?("/")
          raise ArgumentError, "Directory '#{full_path}' must contain a Hash, got #{value.class}" unless value.is_a?(Hash)
          validate_directory!(full_path, value)
        else
          raise ArgumentError, "File '#{full_path}' must contain a String, got #{value.class}" unless value.is_a?(String)
        end
      end
    end

    def validate_skill_md!(content)
      raise ArgumentError, "SKILL.md must be a string" unless content.is_a?(String)
      raise ArgumentError, "SKILL.md cannot be empty" if content.strip.empty?

      parsed = parse_skill_md(content)
      frontmatter = parsed[:frontmatter]

      raise ArgumentError, "SKILL.md must contain YAML frontmatter" if frontmatter.empty?
      raise ArgumentError, "SKILL.md frontmatter must contain 'name'" unless frontmatter["name"].present?
      raise ArgumentError, "SKILL.md frontmatter must contain 'description'" unless frontmatter["description"].present?
      raise ArgumentError, "SKILL.md description must be 1024 characters or fewer" if frontmatter["description"].to_s.length > 1024

      validate_name_format!(frontmatter["name"])
    end

    def validate_name_format!(name)
      # name must be lowercase, kebab-case
      unless name.match?(/\A[a-z0-9]+(-[a-z0-9]+)*\z/)
        raise ArgumentError, "SKILL.md name must be lowercase kebab-case (got: '#{name}')"
      end
    end

    def extract_frontmatter(content)
      # YAML frontmatter is delimited by --- at start and end
      match = content.match(/\A---\s*\n(.*?)\n---\s*\n?(.*)\z/m)

      if match
        yaml_content = match[1]
        body = match[2]

        begin
          # Date and Time because publishers stamp manifests with an unquoted
          # `updated: 2026-09-30`, which YAML reads as a Date, and without them
          # a skill synced from such a repository would not index at all.
          frontmatter = YAML.safe_load(yaml_content, permitted_classes: [Symbol, Date, Time]) || {}
          frontmatter = frontmatter.transform_keys(&:to_s) if frontmatter.is_a?(Hash)
          [frontmatter, body.strip]
        rescue Psych::SyntaxError => e
          # LLM-written frontmatter often contains unquoted values with colons (e.g.
          # "Example triggers: \"do X\""), which YAML rejects as ambiguous mappings.
          # Fall back to a simple line-by-line parser: each line is "key: rest-of-line".
          frontmatter = parse_frontmatter_leniently(yaml_content)
          raise ArgumentError, "Invalid YAML frontmatter in SKILL.md: #{e.message}" unless frontmatter

          [frontmatter, body.strip]
        rescue Psych::Exception => e
          # Well-formed YAML this reader still will not build — an alias, a
          # tagged object. Said the same way as a syntax error, so every caller
          # has one exception to handle rather than Psych's whole family.
          raise ArgumentError, "Invalid YAML frontmatter in SKILL.md: #{e.message}"
        end
      else
        [{}, content.strip]
      end
    end

    # Lenient fallback for simple single-line key: value frontmatter.
    # Treats everything after the first ": " as the string value so that
    # descriptions containing colons don't cause YAML parse failures.
    # Returns nil if any line can't be parsed, so the caller can re-raise.
    def parse_frontmatter_leniently(yaml_content)
      result = {}
      yaml_content.each_line do |line|
        line = line.chomp
        next if line.strip.empty?

        m = line.match(/\A([a-zA-Z_][a-zA-Z0-9_-]*):\s+(.*)\z/)
        return nil unless m

        key = m[1]
        value = m[2].strip
        # Strip surrounding quotes if the LLM added them
        value = value.gsub(/\A(["'])(.*)\1\z/, '\2')
        result[key] = value
      end
      result.empty? ? nil : result
    rescue ArgumentError, EncodingError => e
      # A line that is not valid text (bad byte sequence) cannot be matched;
      # nil tells extract_frontmatter to re-raise the original YAML error.
      Rails.logger.warn("SkillSchemaV1: lenient frontmatter parse failed: #{e.class}: #{e.message}")
      nil
    end
  end
end
