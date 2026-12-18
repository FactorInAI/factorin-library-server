require "test_helper"

# The secret key kept on the storage volume when SECRET_KEY_BASE is unset
# (LibraryServer.stored_secret_key_base): made once, the same to every process
# after, and made again where a start died leaving the file empty.
class SecretKeyBaseTest < ActiveSupport::TestCase
  def with_path
    Dir.mktmpdir { yield File.join(it, "storage", "secret_key_base") }
  end

  test "the first read makes the key, and every read after gets the same one" do
    with_path do |path|
      key = LibraryServer.stored_secret_key_base(path)

      assert_match(/\A\h{128}\z/, key)
      assert_equal key, LibraryServer.stored_secret_key_base(path)
      assert_equal "600", format("%o", File.stat(path).mode & 0o777)
    end
  end

  test "an empty file left by a start that died is given a key" do
    with_path do |path|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "")

      assert_match(/\A\h{128}\z/, LibraryServer.stored_secret_key_base(path))
    end
  end

  test "processes starting together read one key" do
    with_path do |path|
      keys = 4.times.map { Thread.new { LibraryServer.stored_secret_key_base(path) } }.map(&:value)

      assert_equal 1, keys.uniq.size
      assert_equal keys.first, File.read(path)
    end
  end
end
