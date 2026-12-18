# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A disk's upload and download URLs, served as a host routes them
# (StorageTransfersController): the token is the whole credential, for one
# key and one direction, and what comes down cannot run in a browser.
class StorageTransfersControllerTest < ActionDispatch::IntegrationTest
  BASE = "http://www.example.com/storage"

  setup { @root = Dir.mktmpdir("storage-transfers") }
  teardown { FileUtils.rm_rf(@root) }

  def storage = FactorinLibrary.storage

  # The routes a host draws, here alone, so the test needs nothing of either
  # host's own. The controller is loaded first: a run that does not eager load
  # would otherwise load ActionController::Base inside with_routing, and every
  # controller after it would take these routes' helpers in place of the host's.
  def serving(&)
    StorageTransfersController.name
    with_storage(FactorinLibrary::Storage::Disk.new(root: @root)) do
      FactorinLibrary.config.stub(:disk_transfer_url, BASE) do
        with_routing do |routes|
          routes.draw do
            put "/storage/:token", to: "storage_transfers#update"
            get "/storage/:token", to: "storage_transfers#show"
          end
          yield
        end
      end
    end
  end

  def path_of(url) = url.delete_prefix("http://www.example.com")

  test "an upload URL takes the bytes at its key, and the download URL gives them back" do
    serving do
      put path_of(storage.upload_url(key: "staged/report.pdf")), params: "%PDF-1.4 body",
        headers: {"Content-Type" => "application/pdf"}
      assert_response :ok
      assert_equal "%PDF-1.4 body", storage.get(key: "staged/report.pdf")

      get path_of(storage.download_url(key: "staged/report.pdf", disposition: %(attachment; filename="report.pdf")))
      assert_response :ok
      assert_equal "%PDF-1.4 body", response.body
      assert_equal "application/pdf", response.media_type
      assert_equal %(attachment; filename="report.pdf"), response.headers["Content-Disposition"]
      assert_equal "nosniff", response.headers["X-Content-Type-Options"]
      assert_includes response.headers["Content-Security-Policy"], "sandbox"
    end
  end

  test "an upload of any type is kept as the bytes sent, never parsed, and comes down as the type recorded" do
    serving do
      put path_of(storage.upload_url(key: "staged/broken.json")), params: "{not json",
        headers: {"Content-Type" => "application/json"}
      assert_response :ok
      assert_equal "{not json", storage.get(key: "staged/broken.json")

      put path_of(storage.upload_url(key: "staged/form.bin")), params: "a=1&b=2",
        headers: {"Content-Type" => "application/x-www-form-urlencoded"}
      assert_response :ok
      assert_equal "a=1&b=2", storage.get(key: "staged/form.bin")

      get path_of(storage.download_url(key: "staged/form.bin", content_type: "audio/mpeg"))
      assert_response :ok
      assert_equal "audio/mpeg", response.media_type
    end
  end

  test "a token for the other direction, a forged one or an expired one is refused" do
    serving do
      storage.put(key: "kept.txt", io: StringIO.new("kept"), content_type: "text/plain")

      put path_of(storage.download_url(key: "kept.txt")), params: "overwritten"
      assert_response :forbidden
      get path_of(storage.upload_url(key: "kept.txt"))
      assert_response :forbidden
      put "/storage/forged", params: "overwritten"
      assert_response :forbidden

      url = storage.upload_url(key: "kept.txt", expires_in: 60)
      travel 61.seconds do
        put path_of(url), params: "overwritten"
      end
      assert_response :forbidden
      assert_equal "kept", storage.get(key: "kept.txt")
    end
  end

  test "a body over the library's attachment limit is refused, and nothing is kept" do
    serving do
      AttachmentManager.stub(:max_size, 4) do
        put path_of(storage.upload_url(key: "staged/big.bin")), params: "too large"
      end
      assert_response :content_too_large
      refute storage.exists?(key: "staged/big.bin")
    end
  end

  test "a download of a key with nothing at it is not found" do
    serving do
      get path_of(storage.download_url(key: "missing.bin"))
      assert_response :not_found
    end
  end
end
