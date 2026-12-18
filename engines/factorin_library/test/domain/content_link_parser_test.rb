# frozen_string_literal: true

require "test_helper"

# The links a body writes, where it writes them.
class ContentLinkParserTest < ActiveSupport::TestCase
  def references(body) = ContentLinkParser.links(body).map(&:reference)

  test "reads markdown links, images, wikilinks, embeds and reference definitions" do
    body = <<~MD
      See [the plan](../Notes/plan.md "Plan") and ![diagram](diagram.png).
      Then [[Roadmap]], [[Notes/Ideas|ideas]] and ![[sketch.png]].
      [spec]: Research/spec.md
    MD

    assert_equal %w[../Notes/plan.md diagram.png Roadmap Notes/Ideas sketch.png Research/spec.md], references(body)
  end

  test "leaves the heading and the alias out of the reference" do
    assert_equal %w[plan.md Roadmap], references("[a](plan.md#top) and [[Roadmap#Next steps|the roadmap]]")
  end

  test "reads a markdown target in angle brackets, spaces and all" do
    assert_equal ["My Note.md"], references("[a](<My Note.md>)")
  end

  test "nothing in code is a link" do
    body = <<~MD
      `[[inline]]` and ``[a](b.md)``
      ```
      [[fenced]]
      [a](fenced.md)
      ```
      [[real]]
    MD

    assert_equal ["real"], references(body)
  end

  test "a URL, a mail address, a bare heading and a footnote name nothing in a library" do
    body = "[web](https://example.com) [mail](mailto:a@b.c) [top](#top) [x](//cdn/x.png)\n[^1]: a footnote"

    assert_empty references(body)
  end

  test "each link's offset is where its reference starts, so a rewrite touches nothing else" do
    body = "See [plan](Notes/plan.md#top) and [[Notes/plan|the plan]]."
    links = ContentLinkParser.links(body)

    links.each { |link| assert_equal link.reference, body[link.offset, link.length] }
    rewritten = ContentLinkParser.rewrite(body, {links[0] => "Archive/plan.md", links[1] => "Archive/plan"})

    assert_equal "See [plan](Archive/plan.md#top) and [[Archive/plan|the plan]].", rewritten
  end

  test "a bare name is one segment" do
    bare, path = ContentLinkParser.links("[[plan]] [[Notes/plan]]")

    assert bare.bare?
    refute path.bare?
    assert bare.wikilink?
  end
end
