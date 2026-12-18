# frozen_string_literal: true

require "test_helper"

# The library's seven size limits, in every host: each is set by its
# environment variable, defaults to the value beside it, and is read live by
# the class that enforces it.
class FactorinLibrary::ConfigurationTest < ActiveSupport::TestCase
  LIMITS = FactorinLibrary::Configuration::LIMITS

  # The class that enforces each limit, asked for it.
  READERS = {
    attachment_max_bytes: -> { AttachmentManager.max_size },
    version_max_bytes: -> { ContentVersion.max_size },
    attachment_inline_bytes: -> { AttachmentManager.inline_threshold_size },
    mcp_inline_bytes: -> { Attachments::WriteTool.max_bytes },
    preview_max_bytes: -> { FilePreviewHelper.max_preview_size },
    text_diff_max_bytes: -> { ContentVersionDiffBuilder.textual_diff_max_bytes },
    folder_upload_max_bytes: -> { FolderUploader.max_total_bytes }
  }.freeze

  test "there are seven limits, each with a FACTORIN_ variable" do
    assert_equal 7, LIMITS.size
    LIMITS.each_value { |(variable, _default)| assert_match(/\AFACTORIN_\w+_BYTES\z/, variable) }
  end

  test "each limit is set by its environment variable, and defaults without it" do
    LIMITS.each do |attribute, (variable, default)|
      assert_equal 12_345, with_variable(variable, "12345") { FactorinLibrary::Configuration.new.public_send(attribute) },
        "#{variable} sets #{attribute}"
      assert_equal default, with_variable(variable, nil) { FactorinLibrary::Configuration.new.public_send(attribute) },
        "#{attribute} defaults to #{default}"
    end
  end

  test "a variable that is not a number is refused at boot" do
    variable = LIMITS.fetch(:attachment_max_bytes).first
    assert_raises(ArgumentError) { with_variable(variable, "lots") { FactorinLibrary::Configuration.new } }
  end

  test "the class enforcing each limit reads the configuration on each call" do
    assert_equal LIMITS.keys.sort, READERS.keys.sort

    READERS.each do |attribute, reader|
      before = FactorinLibrary.config.public_send(attribute)
      begin
        FactorinLibrary.config.public_send(:"#{attribute}=", before + 1)
        assert_equal before + 1, reader.call, "#{attribute} is read live"
      ensure
        FactorinLibrary.config.public_send(:"#{attribute}=", before)
      end
    end
  end

  private

  def with_variable(name, value)
    before = ENV[name]
    ENV[name] = value
    yield
  ensure
    ENV[name] = before
  end
end
