require "test_helper"

module Versions
  # Where a version came from, in a word, read off the record
  # (VersionSourceLabel) or handed in as label:.
  class SourceBadgeComponentTest < ViewComponent::TestCase
    # A record that knows its source and labels it the core's way.
    SourceOnly = Struct.new(:source) { include VersionSourceLabel }

    test "the library's own surfaces each read as a word" do
      {
        "editor" => "Editor", "upload" => "Upload", "git" => "Git import",
        "mcp" => "MCP", "rollback" => "Rollback", "system" => "System"
      }.each do |source, label|
        assert_equal label, VersionSourceLabel.for(source)
        assert_equal label, Versions::SourceBadgeComponent.new(record: SourceOnly.new(source)).label
      end
    end

    # Seeded content is not a kind of its own: the source a seed writes reads
    # the same as any other system write.
    test "a seeded version reads as an ordinary system version" do
      assert_equal VersionSourceLabel.for("system"), VersionSourceLabel.for("copy_sync")

      render_inline Versions::SourceBadgeComponent.new(record: SourceOnly.new("copy_sync"), variant: "badge")
      assert_text "System"
    end

    test "a source nobody names reads 'Unknown'" do
      assert_equal "Unknown", Versions::SourceBadgeComponent.new(record: SourceOnly.new("mystery")).label
      assert_equal "Unknown", Versions::SourceBadgeComponent.new.label
    end

    test "a version answers its own label" do
      user = create_user!("author")
      library = create_library!(name: "Badge Orchard", owner: user)
      version = create_note!(library: library, user: user, source: "editor").item.current_version

      assert_equal version.source_label, Versions::SourceBadgeComponent.new(record: version).label
    end

    test "a label handed in wins over the record's" do
      component = Versions::SourceBadgeComponent.new(record: SourceOnly.new("editor"), label: "Claude")
      assert_equal "Claude", component.label
    end

    # One tone, not ten: a source is provenance, and the label already says
    # which in words.
    test "the badge is one muted pill whatever the source, and plain text without the variant" do
      render_inline Versions::SourceBadgeComponent.new(record: SourceOnly.new("git"), variant: "badge")
      assert_selector "span.rounded-full.bg-muted.text-muted-foreground", text: "Git import"

      render_inline Versions::SourceBadgeComponent.new(record: SourceOnly.new("upload"), variant: "badge")
      assert_selector "span.rounded-full.bg-muted.text-muted-foreground", text: "Upload"

      render_inline Versions::SourceBadgeComponent.new(label: "Editor")
      assert_selector "span", text: "Editor"
      assert_no_selector "span.rounded-full"
    end
  end
end
