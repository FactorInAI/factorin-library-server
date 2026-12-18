# frozen_string_literal: true

require "test_helper"

# GitHub is answered at Net::HTTP, so the fetcher's own request, status
# handling and parsing all run and nothing leaves the process.
class GithubRepoFetcherTest < ActiveSupport::TestCase
  LICENSE_URL = "https://api.github.com/repos/cloudflare/skills/license"

  def fetcher
    GithubRepoFetcher.new("cloudflare/skills", token: nil)
  end

  test "license_spdx_id returns GitHub's detected SPDX id" do
    github_answers(200, {license: {spdx_id: "Apache-2.0", name: "Apache License 2.0"}}.to_json) do
      assert_equal "Apache-2.0", fetcher.license_spdx_id
    end
  end

  test "license_spdx_id returns nil when the repo has no detected license (404)" do
    github_answers(404, '{"message":"Not Found"}') do
      assert_nil fetcher.license_spdx_id
    end
  end

  test "license_spdx_id returns nil for an unrecognized (NOASSERTION) license" do
    github_answers(200, {license: {spdx_id: "NOASSERTION"}}.to_json) do
      assert_nil fetcher.license_spdx_id
    end
  end

  test "license_label returns the SPDX id when GitHub recognizes the license" do
    github_answers(200, {name: "LICENSE", license: {spdx_id: "MIT"}}.to_json) do
      assert_equal "MIT", fetcher.license_label
    end
  end

  test "license_label points at the file when GitHub cannot match it (NOASSERTION)" do
    github_answers(200, {name: "LICENSE.md", license: {spdx_id: "NOASSERTION", key: "other"}}.to_json) do
      assert_equal "See LICENSE.md", fetcher.license_label
      assert_nil fetcher.license_spdx_id, "the SPDX reader keeps its narrower meaning"
    end
  end

  test "license_label returns nil when the repo has no license file (404)" do
    github_answers(404, "") do
      assert_nil fetcher.license_label
    end
  end

  test "license_spdx_id returns nil on a server error rather than raising" do
    github_answers(500, "boom") do
      assert_nil fetcher.license_spdx_id
    end
  end

  private

  # Answers every request made inside the block with `status` and `body`,
  # after checking it asked for LICENSE_URL. A failed assertion is not a
  # StandardError, so the fetcher's own rescue does not swallow it.
  def github_answers(status, body)
    test = self
    response = Net::HTTPResponse::CODE_TO_OBJ.fetch(status.to_s).new("1.1", status.to_s, "")
    response.define_singleton_method(:body) { body }

    http = Object.new
    http.define_singleton_method(:use_ssl=) { |_| }
    http.define_singleton_method(:read_timeout=) { |_| }
    connect = lambda do |host, port|
      http.define_singleton_method(:request) do |request|
        test.assert_equal LICENSE_URL, "https://#{host}#{request.path}"
        test.assert_equal 443, port
        response
      end
      http
    end

    Net::HTTP.stub(:new, connect) { yield }
  end
end
