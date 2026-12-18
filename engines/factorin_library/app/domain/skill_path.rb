# frozen_string_literal: true

# Resolves and writes the relative skill paths a requirement declaration
# carries, on path strings alone: no rows, no library. The package root is
# the library root in a library and the bundle root in a bundle; either way
# a path is a list of segments below it.
#
#   SkillPath.resolve("Mail/Prompts", "../normalize-mail/SKILL.md")
#   # => "Mail/normalize-mail" (the skill folder's path)
#   SkillPath.resolve("", "../x/SKILL.md")
#   # => raises SkillPath::OutsideRoot
#   SkillPath.relative("Mail/Prompts", "Mail/normalize-mail")
#   # => "../normalize-mail/SKILL.md"
#
# `..` is applied a step at a time and may never leave the root, even when a
# later step would come back in. Segments are case-sensitive.
module SkillPath
  class OutsideRoot < StandardError; end

  module_function

  # The path of the skill folder `relative` names from the folder at
  # `base` ("" for the root).
  def resolve(base, relative)
    stack = segments(base)
    parts = relative.to_s.split("/")
    raise ArgumentError, "#{relative.inspect} does not name a SKILL.md" unless parts.last == RequirementsDeclaration::SKILL_FILENAME

    raise ArgumentError, "#{relative.inspect} has a . or empty segment" if parts.any? { |part| part.in?([".", ""]) }

    parts[0...-1].each do |part|
      case part
      when ".."
        raise OutsideRoot, "#{relative} leaves the package root" if stack.empty?

        stack.pop
      else
        stack << part
      end
    end
    raise ArgumentError, "#{relative.inspect} names no skill folder" if stack.empty?

    stack.join("/")
  end

  # The path from the folder at `base` to the SKILL.md of the skill folder at
  # `target`.
  def relative(base, target)
    from = segments(base)
    to = segments(target)
    common = 0
    common += 1 while common < from.size && common < to.size && from[common] == to[common]
    (([".."] * (from.size - common)) + to.drop(common) + [RequirementsDeclaration::SKILL_FILENAME]).join("/")
  end

  def segments(path)
    path.to_s.split("/").reject(&:empty?)
  end
end
