# frozen_string_literal: true

require "test_helper"
require "net/http"
require_relative "adapter_contract"

# The S3-compatible adapter against a real store: the S3 test store in CI, named by
# FACTORIN_TEST_S3_ENDPOINT. Without one every case skips, saying so, rather
# than standing the store in: what is under test is that the adapter speaks
# the S3 API, which only a store can answer.
class FactorinLibrary::Storage::S3Test < ActiveSupport::TestCase
  include StorageAdapterContract

  def storage = @storage ||= require_s3_test_storage

  test "a presigned download URL serves the bytes" do
    stored = fresh_key("presigned.txt")
    store_bytes(stored, "fetched directly", content_type: "text/plain")

    response = Net::HTTP.get_response(URI(storage.download_url(key: stored, expires_in: 60)))
    assert_equal "200", response.code
    assert_equal "fetched directly", response.body
  end

  test "a download URL carries the disposition it was asked for" do
    stored = fresh_key("saved.txt")
    store_bytes(stored, "saved", content_type: "text/plain")

    url = storage.download_url(key: stored, disposition: %(attachment; filename="saved.txt"))
    response = Net::HTTP.get_response(URI(url))
    assert_equal %(attachment; filename="saved.txt"), response["Content-Disposition"]
  end

  test "bytes PUT to a presigned upload URL land at its key" do
    stored = fresh_key("uploaded.bin")
    assert storage.uploads?
    uri = URI(storage.upload_url(key: stored, expires_in: 300))

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") do |http|
      http.request(Net::HTTP::Put.new(uri), "uploaded directly")
    end
    assert_equal "200", response.code
    assert_equal "uploaded directly", storage.get(key: stored)
  end

  test "a copy records the content type it is given" do
    source = fresh_key("source.bin")
    dest = fresh_key("dest.txt")
    store_bytes(source, "text after all", content_type: "application/octet-stream")

    storage.copy(src_key: source, dest_key: dest, content_type: "text/plain")
    assert_equal "text/plain", storage.client.head_object(bucket: storage.bucket, key: dest).content_type
  end

  test "a pointer naming another bucket is not held here" do
    refute storage.holds?({"key" => "k", "bucket" => "#{storage.bucket}-elsewhere"})
    assert_equal "s3", storage.provider
  end

  test "a refused upload leaves no multipart upload open" do
    stored = fresh_key
    assert_raises(FactorinLibrary::Storage::BodyTooLarge) { store_bytes(stored, "x" * 11, max_bytes: 10) }

    open_uploads = storage.client.list_multipart_uploads(bucket: storage.bucket, prefix: stored).uploads
    assert_empty open_uploads
  end

  # No store is asked: the client is the SDK's own stub, failing as it does
  # when a connection cannot be made and its retries are spent.
  test "a store that cannot be reached is a DownloadError" do
    unreachable = failing_storage { Seahorse::Client::NetworkingError.new(SocketError.new("connection refused")) }

    error = assert_raises(FactorinLibrary::Storage::DownloadError) { unreachable.get(key: "k") }
    assert_match(/Failed to download k/, error.message)
    assert_raises(FactorinLibrary::Storage::DownloadError) { unreachable.stream(key: "k") { nil } }
  end

  test "a body that fails its checksum is a DownloadError" do
    corrupt = failing_storage { Aws::Errors::ChecksumError.new("Checksum validation failed!") }

    error = assert_raises(FactorinLibrary::Storage::DownloadError) { corrupt.get(key: "k") }
    assert_match(/Failed to download k/, error.message)
    assert_raises(FactorinLibrary::Storage::DownloadError) { corrupt.stream(key: "k") { nil } }
  end

  private

  # The block builds the error once the SDK is loaded, which names its class.
  def failing_storage
    require "aws-sdk-s3"
    client = Aws::S3::Client.new(region: "us-east-1", stub_responses: true, retry_limit: 0)
    client.stub_responses(:get_object, yield)
    FactorinLibrary::Storage::S3.new(bucket: "failing", client: client)
  rescue LoadError
    skip("the aws-sdk-s3 gem is not bundled in this host")
  end
end
