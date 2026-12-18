require "test_helper"

# What a version's diff shows, for each kind a version carries. Versions are
# built and never saved: the builder reads their payloads and the item's path.
class ContentVersionDiffBuilderTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Diffs", owner: create_user!("owner"))
    @prompt_item = create_prompt!(library: @library, name: "Prompt").item
    @note_item = create_note!(library: @library, name: "Note").item
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  def prompt_payload(body)
    {"body" => body, "input_schema" => {}, "output_schema" => {}}
  end

  def build_version(content_item:, payload:, version_number: 1)
    v = ContentVersion.new(
      content_item: content_item,
      version_number: version_number,
      payload: payload,
      schema_version: "1.0",
      source: "editor"
    )
    # Set checksum without saving
    v.checksum = ContentVersion.calculate_checksum(payload)
    v
  end

  def call(previous_version:, current_version:)
    ContentVersionDiffBuilder.call(previous_version: previous_version, current_version: current_version)
  end

  # ---------------------------------------------------------------------------
  # Prompt — version 1 (no previous)
  # ---------------------------------------------------------------------------

  test "prompt v1 returns all-add diff with new file header" do
    item = @prompt_item
    payload = prompt_payload("Hello world\nSecond line")
    curr = build_version(content_item: item, payload: payload)

    diff = call(previous_version: nil, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "diff --git a/dev/null b/#{@prompt_item.path}"
    assert_includes diff, "new file mode 100644"
    assert_includes diff, "--- /dev/null"
    assert_includes diff, "+++ b/#{@prompt_item.path}"
    assert_includes diff, "@@ -0,0 +"
    assert_includes diff, "+Hello world"
    assert_includes diff, "+Second line"
    refute_match(/^-[^-]/, diff)  # no deletion lines (lines starting with single -)
  end

  # ---------------------------------------------------------------------------
  # Prompt — changed body
  # ---------------------------------------------------------------------------

  test "prompt v2 returns unified diff of body change" do
    item = @prompt_item

    prev_payload = prompt_payload("Original line one\nOriginal line two\nShared line")
    curr_payload = prompt_payload("Original line one\nChanged line two\nShared line")

    prev = build_version(content_item: item, payload: prev_payload, version_number: 1)
    curr = build_version(content_item: item, payload: curr_payload, version_number: 2)

    diff = call(previous_version: prev, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "diff --git a/#{@prompt_item.path} b/#{@prompt_item.path}"
    assert_includes diff, "--- a/#{@prompt_item.path}"
    assert_includes diff, "+++ b/#{@prompt_item.path}"
    assert_includes diff, "@@"
    assert_includes diff, "-Original line two"
    assert_includes diff, "+Changed line two"
    assert_includes diff, " Original line one"  # context line
  end

  # ---------------------------------------------------------------------------
  # Prompt — identical payloads
  # ---------------------------------------------------------------------------

  test "returns nil when body is unchanged" do
    item = @prompt_item
    payload = prompt_payload("Same content")
    prev = build_version(content_item: item, payload: payload, version_number: 1)
    curr = build_version(content_item: item, payload: payload, version_number: 2)

    assert_nil call(previous_version: prev, current_version: curr)
  end

  # ---------------------------------------------------------------------------
  # Skill
  # ---------------------------------------------------------------------------
  #
  # A skill is a Folder (kind "skill"), not a ContentItem, so no ContentItem
  # can carry kind "skill" (see ContentItemTest#"kind must be one of the
  # configured kinds"). No ContentVersion represents a whole skill's tree in
  # one payload either: SKILL.md and each support file are their own
  # ContentItem with their own versions, diffed like any other note (see the
  # "note" coverage below). The `when "skill"` branch in
  # ContentVersionDiffBuilder is reached by no ContentItem kind, so nothing
  # here builds one against an invalid kind.

  # ---------------------------------------------------------------------------
  # Note
  # ---------------------------------------------------------------------------

  test "note v1 returns all-add diff" do
    item = @note_item
    curr = build_version(content_item: item, payload: {"body" => "Hello world\n"})
    diff = call(previous_version: nil, current_version: curr)
    assert_not_nil diff
    assert_includes diff, "new file mode"
    assert_includes diff, "+Hello world"
  end

  test "note diff shows changed body lines" do
    item = @note_item
    prev = build_version(content_item: item, payload: {"body" => "before\n"}, version_number: 1)
    curr = build_version(content_item: item, payload: {"body" => "after\n"}, version_number: 2)
    diff = call(previous_version: prev, current_version: curr)
    assert_not_nil diff
    assert_includes diff, "-before"
    assert_includes diff, "+after"
  end

  test "a change to the frontmatter alone is a change to the file" do
    item = @prompt_item
    before = prompt_payload("Same body\n").merge("user_frontmatter" => {"metadata" => {"com.factorin.integrations" => {"skills" => ["a"]}}})
    after = prompt_payload("Same body\n").merge("user_frontmatter" => {"metadata" => {"com.factorin.requirements" => {"skills" => ["a"]}}})
    prev = build_version(content_item: item, payload: before, version_number: 1)
    curr = build_version(content_item: item, payload: after, version_number: 2)

    diff = call(previous_version: prev, current_version: curr)
    assert_includes diff, "-  com.factorin.integrations:"
    assert_includes diff, "+  com.factorin.requirements:"
    assert_not_includes diff, "+Same body"
  end

  test "a note's first version shows its frontmatter" do
    curr = build_version(content_item: @note_item, payload: {"body" => "Hello\n", "user_frontmatter" => {"tags" => ["x"]}})
    diff = call(previous_version: nil, current_version: curr)
    assert_includes diff, "+tags:"
    assert_includes diff, "+Hello"
  end

  test "a removal diffs everything a version holds away, frontmatter included" do
    curr = build_version(content_item: @note_item, payload: {"body" => "Hello\n", "user_frontmatter" => {"tags" => ["x"]}})
    diff = ContentVersionDiffBuilder.removal(curr)

    assert_includes diff, "deleted file mode"
    assert_includes diff, "+++ /dev/null"
    assert_includes diff, "-tags:"
    assert_includes diff, "-Hello"
  end

  test "an attachment diffs as text by its type and size alone" do
    assert ContentVersionDiffBuilder.diffs_as_text?({"content_type" => "text/yaml", "byte_size" => 20})
    refute ContentVersionDiffBuilder.diffs_as_text?({"content_type" => "image/png", "byte_size" => 4})
    refute ContentVersionDiffBuilder.diffs_as_text?({"content_type" => "text/plain", "byte_size" => ContentVersionDiffBuilder.textual_diff_max_bytes + 1})
    refute ContentVersionDiffBuilder.diffs_as_text?(nil)
  end

  # ---------------------------------------------------------------------------
  # Attachment
  # ---------------------------------------------------------------------------

  def attachment_item
    @attachment_item ||= ContentItem.create!(library: @library, kind: "attachment", name: "notes.txt")
  end

  def inline_pointer(content, content_type: "text/plain", byte_size: nil)
    {"provider" => "inline", "content" => content, "content_type" => content_type,
     "byte_size" => byte_size || content.bytesize, "etag" => Digest::MD5.hexdigest(content)}
  end

  def stored_pointer(content_type:, byte_size:, etag:, key: "attachments/x/1/y")
    {"provider" => "local", "key" => key, "content_type" => content_type, "byte_size" => byte_size, "etag" => etag}
  end

  test "inline text attachment diffs its actual bytes" do
    item = attachment_item
    prev = build_version(content_item: item, payload: {"file" => inline_pointer("before\n")}, version_number: 1)
    curr = build_version(content_item: item, payload: {"file" => inline_pointer("after\n")}, version_number: 2)

    diff = call(previous_version: prev, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "-before"
    assert_includes diff, "+after"
  end

  # Storage returns binary; a stored text file is diffed as the UTF-8 its
  # inline neighbor already is, so an accented line compares and renders.
  test "a stored text attachment diffs as UTF-8 against an inline one" do
    item = attachment_item
    prev = build_version(content_item: item, payload: {"file" => inline_pointer("café\n")}, version_number: 1)
    curr = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "text/plain", byte_size: 8, etag: "bbb")},
      version_number: 2
    )

    diff = FactorinLibrary.storage.stub(:get, "crème\n".b) { call(previous_version: prev, current_version: curr) }

    assert_equal Encoding::UTF_8, diff.encoding
    assert_includes diff, "-café"
    assert_includes diff, "+crème"
  end

  test "binary attachment diffs content_type/byte_size as metadata" do
    item = attachment_item
    prev = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "image/png", byte_size: 100, etag: "aaa")},
      version_number: 1
    )
    curr = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "image/png", byte_size: 250, etag: "bbb")},
      version_number: 2
    )

    diff = call(previous_version: prev, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "-byte_size: 100"
    assert_includes diff, "+byte_size: 250"
    refute_includes diff, "+content_type" # unchanged, so it appears only as context
    refute_includes diff, "-content_type"
  end

  test "a same-size binary swap still shows a change marker" do
    item = attachment_item
    prev = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "image/png", byte_size: 100, etag: "aaa")},
      version_number: 1
    )
    curr = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "image/png", byte_size: 100, etag: "bbb")},
      version_number: 2
    )

    diff = call(previous_version: prev, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "content: replaced (same byte_size and content_type)"
  end

  test "a stored textual attachment over the diff cap falls back to a metadata diff" do
    item = attachment_item
    big_size = ContentVersionDiffBuilder.textual_diff_max_bytes + 1
    prev = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "text/plain", byte_size: big_size, etag: "aaa")},
      version_number: 1
    )
    curr = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "text/plain", byte_size: big_size + 10, etag: "bbb")},
      version_number: 2
    )

    diff = call(previous_version: prev, current_version: curr)

    assert_not_nil diff
    assert_includes diff, "-byte_size: #{big_size}"
    assert_includes diff, "+byte_size: #{big_size + 10}"
  end

  # application/octet-stream reads as textual, so a binary file uploaded under
  # it must not reach the text diff, where its NUL bytes would make Postgres
  # refuse the diff column's update ("string contains null byte").
  test "a textual-typed attachment whose bytes hold a NUL diffs as metadata" do
    item = attachment_item
    prev = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "application/octet-stream", byte_size: 6, etag: "aaa")},
      version_number: 1
    )
    curr = build_version(
      content_item: item,
      payload: {"file" => stored_pointer(content_type: "application/octet-stream", byte_size: 9, etag: "bbb")},
      version_number: 2
    )
    bytes = {"attachments/x/1/y" => "a\0b\0c\n".b}

    diff = FactorinLibrary.storage.stub(:get, ->(key:) { bytes.fetch(key) }) do
      call(previous_version: prev, current_version: curr)
    end

    refute_includes diff, "\0"
    assert_includes diff, "-byte_size: 6"
    assert_includes diff, "+byte_size: 9"
  end

  test "identical attachment payloads produce no diff" do
    item = attachment_item
    pointer = stored_pointer(content_type: "image/png", byte_size: 100, etag: "aaa")
    prev = build_version(content_item: item, payload: {"file" => pointer}, version_number: 1)
    curr = build_version(content_item: item, payload: {"file" => pointer}, version_number: 2)

    assert_nil call(previous_version: prev, current_version: curr)
  end

  # ---------------------------------------------------------------------------
  # UnifiedDiff module
  # ---------------------------------------------------------------------------

  test "UnifiedDiff returns nil for identical strings" do
    assert_nil ContentVersionDiffBuilder::UnifiedDiff.generate("file.txt", "same\n", "same\n")
  end

  test "UnifiedDiff includes @@ hunk header for changes" do
    diff = ContentVersionDiffBuilder::UnifiedDiff.generate("file.txt", "line1\nline2\n", "line1\nchanged\n")
    assert_includes diff, "@@"
    assert_includes diff, "-line2"
    assert_includes diff, "+changed"
  end

  test "UnifiedDiff emits git-extended header but not index line" do
    diff = ContentVersionDiffBuilder::UnifiedDiff.generate("file.txt", "a\n", "b\n")
    assert_includes diff, "diff --git a/file.txt b/file.txt"
    refute_includes diff, "index "
  end
  # The LCS table grows with the product of the two line counts, so a long
  # file is compared between the lines it opens and closes with in common.
  test "UnifiedDiff compares a long file's changed lines without tabulating the whole of it" do
    lines = (1..3000).map { "line #{it}\n" }
    changed = lines.dup.tap { it[1499] = "changed\n" }
    tabulated = []
    table = ContentVersionDiffBuilder::UnifiedDiff.method(:lcs_table)
    counting = lambda do |a, b|
      tabulated << a.length * b.length
      table.call(a, b)
    end

    diff = ContentVersionDiffBuilder::UnifiedDiff.stub(:lcs_table, counting) do
      ContentVersionDiffBuilder::UnifiedDiff.generate("long.md", lines.join, changed.join)
    end

    assert_equal [1], tabulated
    assert_includes diff, "@@ -1497,7 +1497,7 @@"
    assert_includes diff, "-line 1500\n+changed\n"
  end

  test "UnifiedDiff gives two long files with nothing in common as removed then added, with no table" do
    before = (1..1100).map { "before #{it}\n" }
    after = (1..1100).map { "after #{it}\n" }
    refused = ->(*) { flunk "tabulated #{before.length} lines against #{after.length}" }

    diff = ContentVersionDiffBuilder::UnifiedDiff.stub(:lcs_table, refused) do
      ContentVersionDiffBuilder::UnifiedDiff.generate("long.md", before.join, after.join)
    end

    assert_includes diff, "@@ -1,1100 +1,1100 @@"
    assert_equal [1100, 1100], [diff.scan(/^-before/).size, diff.scan(/^\+after/).size]
  end
end
