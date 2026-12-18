# frozen_string_literal: true

require "test_helper"

class TextBytesTest < ActiveSupport::TestCase
  test "bytes that decode as UTF-8 are text" do
    assert_equal "café\n", TextBytes.decode("café\n".b)
    assert_equal Encoding::UTF_8, TextBytes.decode("x".b).encoding
  end

  test "bytes that do not decode are not text" do
    assert_nil TextBytes.decode("\x89PNG\r\n\x1a\n".b)
    assert_nil TextBytes.decode(nil)
  end
end
