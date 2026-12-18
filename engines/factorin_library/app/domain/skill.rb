# A Skill interprets a Folder with kind "skill" as an agent skill: the
# folder's SKILL.md child carries the manifest (frontmatter name/label/
# description per the AgentSkills spec), and the rest of the subtree holds the
# skill's support files as ordinary content items. Unlike the content-item
# facades (Prompt, Note), a skill has no payload of its own — everything
# it exposes is read from the folder and its children.
class Skill
  attr_reader :folder

  def initialize(folder)
    raise ArgumentError, "Expected a skill folder, got #{folder.kind.inspect}" unless folder.skill?
    @folder = folder
  end

  # Semantic constructor to clarify intent
  def self.facade_from(folder)
    new(folder)
  end

  def self.load(id)
    facade_from(Folder.active.find(id))
  end

  def self.load_by_scope!(library:, path:)
    facade_from(Folder.active.skills.find_by!(library: library, path: path))
  end

  delegate :id, :library, :library_id, :path, :created_at, :updated_at,
    :is_archived,
    :in_mirror?, :read_only?,
    :to_key, :persisted?, :model_name,
    :to_gid, :to_gid_param, :to_global_id, :to_sgid, :to_sgid_param, :to_signed_global_id,
    to: :folder

  # The folder names the skill, and nothing else does. Kebab-case per the
  # AgentSkills spec, which is also the identity every installer and the plugin
  # marketplace key on — so a second, prettier name would be one more thing to
  # keep in step with it, and the name it would follow is already readable.
  def name
    folder.name
  end

  # The word the MCP tools and the views say. It is the name; there is nothing
  # else for it to be.
  def label = name

  def description
    frontmatter["description"]
  end

  # Frontmatter first, then the folder chain. The order is what lets an upstream
  # license win for a mirrored skill while a locally set one lives on the folder
  # row, inherited by everything beneath it the way a note's is
  # (Folder#effective_license). Nothing this app writes puts a license in the
  # frontmatter; only a sync does.
  def license
    frontmatter["license"].presence || folder.effective_license || "None"
  end

  # The same without the folder chain: what this skill says for itself, or
  # nil when it is inheriting. The form seeds from this (SkillForm).
  def own_license
    frontmatter["license"].presence || folder.license.presence
  end

  # The SKILL.md manifest at the folder root.
  def skill_md_item
    @skill_md_item ||= folder.content_items.active.find_by(name: SkillSchemaV1::REQUIRED_FILE)
  end

  # Memoized because extract_index reads it three ways — label, description and
  # size — and each current_payload is a query.
  #
  # SkillManager writes the manifest whole into `body`, but a generic file
  # write (an upload, a mirror sync) splits the frontmatter into `user_frontmatter` beside
  # it, so the manifest is the two put back together.
  def skill_md_content
    return @skill_md_content if defined?(@skill_md_content)

    payload = skill_md_item&.current_payload || {}
    @skill_md_content = ContentItem::Frontmatter.render(user_frontmatter: payload["user_frontmatter"],
      body: payload["body"].to_s)
  end

  # What a manifest costs to load. Bytes rather than characters, matching
  # attachment_indexes.byte_size, so the two read the same way.
  def skill_md_byte_size = skill_md_content.bytesize

  def frontmatter = manifest[:frontmatter]

  def body = manifest[:body]

  # Why the manifest's frontmatter could not be read, or nil. A skill with an
  # unreadable one still loads, with no description, so it can be opened and
  # saved back into shape (SkillManager.update! rewrites the manifest whole).
  def manifest_error = manifest[:error]

  # Every file in the skill, by the path it has inside it:
  #
  #   {"SKILL.md" => "…", "references/example.yml" => "…"}
  #
  # Flat because that is the shape every consumer actually wants — the export,
  # the MCP lookup and the directory picker — so none of them nests and
  # re-flattens the same rows. Read through the facade rather
  # than off the payload: SKILL.md is a note and carries its text in `body`,
  # while a support file is an attachment and carries its text as bytes. Both
  # answer #body, and a small text attachment answers it without touching
  # storage.
  #
  # Ordered depth-first, files before subfolders and each alphabetically, which
  # is the order skill files are served in.
  def files
    @files ||= files_for(folder, "")
  end

  # The folders inside the skill, as "references/" and "references/deep/".
  # Read from folder rows, so an empty directory a person made is still there.
  def directories
    @directories ||= Folder.active.where(library_id: folder.library_id)
      .where("path LIKE ?", "#{Folder.sanitize_sql_like(folder.path)}/%")
      .order(:path).pluck(:path)
      .map { |descendant| "#{descendant.delete_prefix("#{folder.path}/")}/" }
  end

  # The nested shape — files as "name" => body, subfolders as "name/" => {…}.
  # Derived from #files rather than read separately, so there is one thing
  # reading rows and the nesting is a pure rearrangement of it.
  def tree
    @tree ||= files.each_with_object({}) do |(file_path, body), root|
      *dirs, name = file_path.split("/")
      node = dirs.reduce(root) { |acc, dir| acc["#{dir}/"] ||= {} }
      node[name] = body
    end
  end

  # Files in the conventional support directories, without their prefix.
  def references = files_under("references/")

  def assets = files_under("assets/")

  def scripts = files_under("scripts/")

  # A JSON payload represents skill files as text. Downloads use FolderExporter
  # and preserve the original bytes, including binary support files.
  def self.as_text(bytes)
    text = bytes.to_s
    text = text.dup.force_encoding(Encoding::UTF_8) unless text.encoding == Encoding::UTF_8
    text.valid_encoding? ? text : text.scrub("?")
  end

  def extract_index
    {
      folder_id: folder.id,
      library_id: folder.library_id,
      created_at: folder.created_at,
      updated_at: folder.updated_at,
      name: name,
      label: label,
      path: path,
      description: description.to_s,
      is_archived: folder.is_archived,
      source: folder.enclosing_mirror&.source.presence || "local",
      skill_md_byte_size: skill_md_byte_size,
      ai_status: skill_md_item&.ai_status
    }
  end

  # Concession for Rails routing helpers
  def to_param
    path
  end

  private

  def manifest
    @manifest ||= SkillSchemaV1.parse_skill_md_safely(skill_md_content).tap do |parsed|
      Rails.logger.warn("Skill #{folder.path}: #{parsed[:error]}") if parsed[:error]
    end
  end

  def files_for(node, prefix)
    files = node.content_items.active.order(:name).to_h { |item| ["#{prefix}#{item.name}", item.to_facade.body] }
    node.children.active.order(:name).each_with_object(files) do |child, acc|
      acc.merge!(files_for(child, "#{prefix}#{child.name}/"))
    end
  end

  def files_under(prefix)
    files.each_with_object({}) do |(file_path, body), acc|
      next unless file_path.start_with?(prefix)
      name = file_path.delete_prefix(prefix)
      acc[name] = body unless name.include?("/")
    end
  end

  ActiveSupport.run_load_hooks(:skill, self)
end
