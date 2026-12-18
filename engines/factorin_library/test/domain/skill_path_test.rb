# frozen_string_literal: true

require "test_helper"

class SkillPathTest < ActiveSupport::TestCase
  test "resolves relative to the declaring folder" do
    assert_equal "Mail/normalize-mail", SkillPath.resolve("Mail/Prompts", "../normalize-mail/SKILL.md")
    assert_equal "Mail/Prompts/x", SkillPath.resolve("Mail/Prompts", "x/SKILL.md")
    assert_equal "x", SkillPath.resolve("", "x/SKILL.md")
  end

  test "never leaves the root, even to come back in" do
    assert_raises(SkillPath::OutsideRoot) { SkillPath.resolve("", "../x/SKILL.md") }
    assert_raises(SkillPath::OutsideRoot) { SkillPath.resolve("A", "../../A/x/SKILL.md") }
  end

  test "a . or empty segment names nothing" do
    assert_raises(ArgumentError) { SkillPath.resolve("Mail", "./x/SKILL.md") }
    assert_raises(ArgumentError) { SkillPath.resolve("Mail", "x//SKILL.md") }
  end

  test "is case-sensitive" do
    assert_equal "mail/X", SkillPath.resolve("mail", "X/SKILL.md")
  end

  test "relative is the inverse of resolve" do
    [["Mail/Prompts", "Mail/normalize-mail"], ["", "a/b"], ["a/b/c", "d"], ["a", "a/b"]].each do |base, target|
      path = SkillPath.relative(base, target)
      assert_equal target, SkillPath.resolve(base, path), "#{base} -> #{target} via #{path}"
    end
  end
end
