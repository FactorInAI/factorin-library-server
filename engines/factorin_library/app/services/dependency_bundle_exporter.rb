# frozen_string_literal: true

# Exports a prompt or a skill as a dependency bundle: the file itself plus
# every skill a prompt requires, in one ZIP whose root is the package root the
# prompt's paths resolve against. A skill requires integrations only, so a
# skill's bundle is the skill.
#
#   result = DependencyBundleExporter.call(root: prompt_item_or_skill_folder, user: current_user)
#   result.zip       # the archive's bytes
#   result.complete? # every declared skill made it in
#   result.problems  # ["fetch-mail requires ../gone/SKILL.md, which is not in this library"]
#
# Layout: a prompt sits at the bundle root, and each skill in a directory of
# its own name beside it, so a prompt's path reads `normalize-mail/SKILL.md`.
# The prompt's declaration is rewritten for that layout, keeping what this
# host ignores as it was written. An unreadable declaration, and an
# integration reference this host does not know, travel byte for byte.
#
# A dependency that is missing or unreadable to `user` means the bundle is
# not complete, but never stops the file itself from exporting.
# Collecting dependencies never goes around a person's access.
#
# Two skills of one name in different folders land as `name` and `name-2`,
# and the second's SKILL.md `name` is set to match, so each skill in the
# bundle still passes the Agent Skills validator (name equals directory).
#
# Separate from the full-library export (LibraryExporter), which stays a plain
# archive of files.
class DependencyBundleExporter
  Result = Data.define(:zip, :problems) do
    def complete? = problems.empty?
  end

  def self.call(...) = new(...).call

  def initialize(root:, user:)
    @root = root
    @user = user
    @problems = []
    @dirs = {}
  end

  def call
    require "zip"

    skills = collect
    bytes = Zip::OutputStream.write_buffer do |zip|
      write_prompt(zip, @root) if @root.is_a?(ContentItem)
      skills.each { |skill| write_skill(zip, skill) }
    end.string
    Result.new(zip: bytes, problems: @problems.uniq)
  end

  private

  # The root when it is a skill, or the skills the prompt declares that
  # `user` may read; assigns each its directory.
  def collect
    skills = @root.is_a?(Folder) ? [@root] : dependencies(@root)
    skills.uniq.each { |skill| @dirs[skill.id] = directory_for(skill) }
    skills.uniq
  end

  # The skills `prompt` declares that `user` may read, noting the rest.
  def dependencies(prompt)
    declaration = declaration(prompt)
    if declaration.unreadable?
      @problems << "#{prompt.name}'s requirement declaration #{declaration.errors.to_sentence}"
      return []
    end

    declaration.skill_paths.filter_map do |relative|
      skill = resolve(prompt, relative)
      if skill.nil?
        @problems << "#{prompt.name} requires #{relative}, which is not in this library"
      elsif !ContentAccess.new(@user, skill).viewable?
        @problems << "#{prompt.name} requires #{relative}, which you cannot read"
        skill = nil
      end
      skill
    end
  end

  def declaration(prompt)
    RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(prompt), skill: false)
  end

  def resolve(prompt, relative)
    Folder.active.skills.find_by(library_id: prompt.library_id, path: SkillPath.resolve(prompt.folder&.path.to_s, relative))
  rescue SkillPath::OutsideRoot, ArgumentError
    nil
  end

  def directory_for(skill)
    taken = @dirs.values
    candidate = skill.name
    counter = 1
    candidate = "#{skill.name}-#{counter += 1}" while taken.include?(candidate)
    candidate
  end

  def write_prompt(zip, item)
    zip.put_next_entry(item.name)
    zip.write(rewritten_bytes(item, ContentBytes.render(kind: item.kind, payload: item.current_payload)))
  end

  def write_skill(zip, skill)
    dir = @dirs.fetch(skill.id)
    write_folder(zip, skill, dir, skill: skill)
  end

  def write_folder(zip, folder, path, skill:)
    zip.put_next_entry("#{path}/")
    folder.content_items.active.order(:name).each do |item|
      bytes = ContentBytes.render(kind: item.kind, payload: item.current_payload)
      bytes = renamed_skill_md(skill, bytes) if folder == skill && item.name == SkillMd::FILENAME
      zip.put_next_entry("#{path}/#{item.name}")
      zip.write(bytes)
    end
    folder.children.active.order(:name).each do |child|
      write_folder(zip, child, "#{path}/#{child.name}", skill: skill)
    end
  end

  # A prompt's declaration, rewritten for the bundle's layout. Left as it is
  # when it is unreadable or nothing changes.
  def rewritten_bytes(prompt, bytes)
    parsed = ContentItem::Frontmatter.parse(bytes)
    declaration = declaration(prompt)
    return bytes if declaration.unreadable? || declaration.skills.empty?

    paths = declaration.skill_paths.map do |relative|
      skill = resolve(prompt, relative)
      dir = skill && @dirs[skill.id]
      dir ? SkillPath.relative("", dir) : relative
    end
    return bytes if paths == declaration.skill_paths

    text = declaration.rewrite(skills: paths)
    ContentItem::Frontmatter.render(user_frontmatter: RequirementsDeclaration.write_into(parsed[:user_frontmatter], text), body: parsed[:body])
  end

  # A skill whose directory had to take a suffix has its SKILL.md name match.
  def renamed_skill_md(skill, bytes)
    return bytes if @dirs.fetch(skill.id) == skill.name

    parsed = ContentItem::Frontmatter.parse(bytes)
    ContentItem::Frontmatter.render(user_frontmatter: parsed[:user_frontmatter].merge("name" => @dirs.fetch(skill.id)), body: parsed[:body])
  end
end
