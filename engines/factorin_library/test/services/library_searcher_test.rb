# frozen_string_literal: true

require "test_helper"

# Body search over the library. The point of these tests is that this searches
# *content*: every other "search" over the index tables is `name ILIKE`,
# because they carry name and path and the body lives in
# content_versions.payload.
class LibrarySearcherTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Searching", owner: @user)
    @folder = FolderManager.create!(library: @library, name: "haystack")
    @nested = FolderManager.create!(library: @library, name: "deeper", parent: @folder)
  end

  def note(name, body, folder: nil, library: @library)
    create_note!(library: library, folder: folder, name: name, body: body).content_item
  end

  def attachment(name, bytes: "haystack", folder: nil)
    AttachmentManager.create!(library: @library, folder: folder, name: name, io: StringIO.new(bytes),
      byte_size: bytes.bytesize, user: @user)
  end

  def search(query, **) = LibrarySearcher.new(library: @library, query: query, **).call

  def found(query, **) = search(query, **).map { it.content_item.id }

  test "finds a note by a string in its body, not its name" do
    item = note("Unrelated title.md", "the needle is in here somewhere")

    results = search("needle")

    assert_equal [item.id], results.map { |r| r.content_item.id }
    assert_equal 1, results.first.matches.first.line_number
    assert_includes results.first.matches.first.text, "needle"
  end

  test "matches case-insensitively and reports every matching line" do
    note("Multi.md", "First NEEDLE line\nnothing here\nsecond needle line")

    matches = search("needle").first.matches

    assert_equal [1, 3], matches.map(&:line_number)
  end

  test "searches only the current version, not superseded ones" do
    item = note("Revised.md", "the needle was here")
    NoteManager.update!(item_id: item.id, body: "it has been removed", user: @user)

    assert_empty search("needle")
  end

  test "does not cross library boundaries" do
    other = create_library!(name: "Elsewhere", owner: create_user!("other"))
    note("Foreign.md", "needle in another library", library: other)

    assert_empty search("needle")
  end

  test "scopes to a folder subtree, including descendants" do
    inside = note("Inside.md", "needle", folder: @folder)
    deep = note("Deep.md", "needle", folder: @nested)
    note("Outside.md", "needle")

    assert_equal [deep.id, inside.id].sort, found("needle", folder: @folder).sort
  end

  test "restricts to the named kinds" do
    note("Note.md", "needle")
    prompt = create_prompt!(library: @library, name: "Prompt.md", body: "needle").content_item

    assert_equal [prompt.id], found("needle", kinds: ["prompt"])
  end

  # What a custom member's search passes: the items their grants reach, so
  # nothing outside one can match.
  test "searches only the items it is handed" do
    shared = note("Shared.md", "needle", folder: @folder)
    note("Private.md", "needle")
    person = create_user!("person")
    grant!(person, @folder)

    assert_equal [shared.id], found("needle", items: ReachableLibraries.for(person).content_items)
  end

  test "exact treats LIKE metacharacters in the query as literal text" do
    literal = note("Literal.md", "a 100% match")
    note("Decoy.md", "a 100 percent match")

    assert_equal [literal.id], found("100%", exact: true)
  end

  test "returns nothing for a blank query rather than everything" do
    note("Anything.md", "content")

    assert_empty search("")
    assert_empty search("   ")
  end

  test "caps the number of items returned" do
    3.times { |i| note("Bulk #{i}.md", "needle") }

    assert_equal 2, search("needle", limit: 2).length
  end

  test "trims a long line around the match rather than returning the whole thing" do
    note("Long.md", "#{"x" * 500} needle #{"y" * 500}")

    text = search("needle").first.matches.first.text

    assert_includes text, "needle"
    assert text.length < 400, "expected a trimmed excerpt, got #{text.length} chars"
    assert text.start_with?("…")
  end

  # ─ Finding a file by its name ─────────────────────────────────────────────
  #
  # An attachment has no body to grep — its payload is a pointer to object
  # storage — so a body-only search could never find one, and every image, PDF
  # and data file in a library would be unreachable except by walking the
  # whole tree. A name is a thing worth searching.

  test "a name match works for notes and prompts too" do
    item = note("quarterly-ada-review.md", "nothing relevant")

    assert_includes found("ada"), item.id
  end

  test "a body match still wins its line numbers" do
    item = note("unrelated.md", "the needle is here")

    result = search("needle").find { it.content_item.id == item.id }

    refute_nil result
    refute_empty result.matches
  end

  test "an item matching by both name and body is returned once" do
    note("needle.md", "needle again")

    results = search("needle")

    assert_equal results.map { it.content_item.id }.uniq.length, results.length
  end

  # Scanning an attachment's payload would mean matching against a storage
  # key. Its NAME is still searched, which is the only way an image or PDF is
  # findable at all.
  test "an attachment matches on its name, never on its stored bytes" do
    item = attachment("needle.bin")

    by_name = search("needle")
    assert_equal [item.id], by_name.map { it.content_item.id }
    assert_empty by_name.first.matches, "there are no body lines behind a name match"

    assert_empty search("haystack"), "the stored bytes must never be searched"
  end

  test "an attachment match reports the file, since there are no lines to show" do
    attachment("ada-headshot.png")

    result = search("headshot").first

    assert_equal "ada-headshot.png", result.content_item.name
    assert_empty result.matches, "a name match has no body lines behind it"
  end

  test "attachment is a selectable kind now that it can match" do
    image = attachment("ada-headshot.png")
    note("ada-notes.md", "x")

    assert_equal [image.id], found("ada", kinds: ["attachment"])
  end

  test "a name search still respects the folder scope" do
    elsewhere = create_folder!(library: @library, name: "elsewhere")
    attachment("ada-headshot.png", folder: elsewhere)
    here = create_folder!(library: @library, name: "here")

    assert_empty search("ada", folder: here)
  end

  test "LIKE wildcards in a name search are searched for, not interpreted" do
    note("ada-notes.md", "nothing relevant")

    assert_empty search("%")
  end

  # ─ Ranked ──────────────────────────────────────────────────────────────────
  #
  # A search ranks: the file whose name and body are about the words comes
  # first, and one that mentions them once comes after it.

  test "the note whose name and body match best ranks above one that mentions the words once" do
    passing = note("Meeting.md", "We talked about many things, and the harbor survey came up once among them.")
    best = note("Harbor survey.md", "The harbor survey covers the north harbor.\nSurvey dates and harbor depths follow.")

    assert_equal [best.id, passing.id], found("harbor survey")
  end

  test "a ranked search finds another form of the same word, and shows the line it is on" do
    item = note("Wiki.md", "intro\nEvery page here is linking to another")

    result = search("links").first

    assert_equal item.id, result.content_item.id
    assert_equal [2], result.matches.map(&:line_number)
  end

  test "what the ranking cannot see, part of a word, is still found when it finds nothing" do
    item = note("Roadmap.md", "the roadmapping session")

    assert_equal [item.id], found("roadmapp")
  end

  test "a query the ranking answers is not scanned literally as well" do
    word = note("Harbor.md", "the harbor at dawn")
    note("Tools.md", "the harborsurvey tool")

    assert_equal [word.id], found("harbor")
    assert_equal 2, found("harbor", exact: true).length
  end

  test "a file saying the word on every line shows its first five" do
    note("Busy.md", (1..12).map { "line #{it} links" }.join("\n"))

    assert_equal [1, 2, 3, 4, 5], search("links").first.matches.map(&:line_number)
  end

  test "exact is unranked and literal" do
    phrase = note("Phrase.md", "harbor survey")
    note("Apart.md", "survey of the harbor")

    assert_equal [phrase.id], found("harbor survey", exact: true)
  end

  test "a query the ranking reads as syntax is not undone by the literal string" do
    note("Closed.md", "the harbor -closed sign")
    open = note("Open.md", "the harbor is open")

    assert_equal [open.id], found("harbor -closed")
  end

  test "a stem found late in a long line is in its excerpt" do
    note("Long.md", "#{"word " * 100}and this one is linking")

    text = search("links").first.matches.first.text

    assert_includes text, "linking"
  end

  test "a word whose stem is not part of it, late in a long line, is in its excerpt" do
    note("Long.md", "#{"word " * 100}and this one is a study")

    text = search("studies").first.matches.first.text

    assert_includes text, "study"
  end

  test "an excerpt is around the word the search matched, not an earlier one containing it" do
    note("Cases.md", "caseStudy #{"filler " * 60}and the study itself")

    text = search("study").first.matches.first.text

    assert_includes text, "the study itself"
  end

  test "brackets a file writes are text, not the marks around a match" do
    note("Cited.md", "⁅citation⁆ #{"filler " * 60}and the study itself")
    note("Short.md", "⁅aside⁆ a study")

    texts = search("study").to_h { |result| [result.content_item.name, result.matches.first.text] }

    assert_includes texts["Cited.md"], "the study itself"
    assert_equal "⁅aside⁆ a study", texts["Short.md"]
  end

  test "a match late in a long frontmatter value is in its excerpt" do
    create_note!(library: @library, name: "Topic.md", body: "nothing to see", user: @user,
      user_frontmatter: {"description" => "#{"word " * 100}and then the harbor"})

    match = search("harbor").first.matches.sole

    assert_includes match.text, "harbor"
  end

  test "a file ranked by its frontmatter says which field matched" do
    create_note!(library: @library, name: "Topic.md", body: "nothing to see", user: @user,
      user_frontmatter: {"topic" => "harbor"})

    match = search("harbor").first.matches.sole

    assert_nil match.line_number
    assert_equal ["topic", "harbor"], [match.field, match.text]
  end

  # ─ Frontmatter ─────────────────────────────────────────────────────────────

  test "a frontmatter filter keeps the files that carry the value, wherever the frontmatter is kept" do
    stored = create_note!(library: @library, name: "Stored.md", body: "draft notes", user: @user,
      user_frontmatter: {"status" => "draft"}).content_item
    inline = note("Inline.md", "---\nstatus: Draft\n---\ndraft notes")
    note("Done.md", "---\nstatus: done\n---\ndraft notes")
    note("Bare.md", "draft notes")

    assert_equal [inline.id, stored.id].sort, found("draft", frontmatter: {"status" => "draft"}).sort
  end

  test "a list value matches when it holds the value, and a filter needs no query" do
    tagged = note("Tagged.md", "---\ntags:\n  - research\n  - basic-memory\n---\nbody")
    note("Other.md", "---\ntags: [design]\n---\nbody")

    assert_equal [tagged.id], found("", frontmatter: {tags: "basic-memory"})
  end

  test "every pair given must match" do
    both = note("Both.md", "---\nstatus: draft\npriority: 1\n---\nbody")
    note("One.md", "---\nstatus: draft\npriority: 2\n---\nbody")

    assert_equal [both.id], found("", frontmatter: {"status" => "draft", "priority" => 1})
  end

  test "a filter narrows an exact search too" do
    kept = note("Kept.md", "---\nstatus: draft\n---\nneedle")
    note("Dropped.md", "needle")

    assert_equal [kept.id], found("needle", exact: true, frontmatter: {"status" => "draft"})
  end

  test "a custom member's filtered search never reaches past their grants" do
    shared = note("Shared.md", "---\nstatus: draft\n---\nbody", folder: @folder)
    note("Private.md", "---\nstatus: draft\n---\nbody")
    person = create_user!("person")
    grant!(person, @folder)

    assert_equal [shared.id], found("", frontmatter: {"status" => "draft"}, items: ReachableLibraries.for(person).content_items)
  end

  test "a filter value that is not a string, a number or true/false is refused" do
    assert_raises(ArgumentError) { search("", frontmatter: {"status" => {"nested" => "x"}}) }
  end
end
