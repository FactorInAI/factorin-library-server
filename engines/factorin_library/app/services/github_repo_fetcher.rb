# frozen_string_literal: true

require "net/http"
require "uri"
require "json"

# Read-only GitHub repository reader. It reads with the token it is given and
# nothing else: nil reads anonymously. Which token a caller should pass is the
# host's business, never a default here, so forgetting the keyword can only
# ever mean anonymous.
#
# Read-only on purpose: a mirror only pulls, so nothing here writes to GitHub
# or needs a token to work.
class GithubRepoFetcher
  class Error < StandardError; end

  API_BASE = "https://api.github.com"
  USER_AGENT = "factorin-rails/1.0"
  READ_TIMEOUT = 30

  def initialize(repo, branch: "main", token: nil)
    @repo = repo
    @branch = branch
    @token = token.presence
  end

  # The commit the branch points at now. A sync that reads at this commit rather
  # than the branch reads one consistent tree, and can say which one it read.
  def head_commit_sha
    sha = JSON.parse(get("#{API_BASE}/repos/#{@repo}/commits/#{@branch}", raw: false))["sha"].to_s
    raise Error, "No commit for #{@repo}@#{@branch}" if sha.empty?
    sha
  rescue JSON::ParserError => e
    raise Error, "Unparseable commit for #{@repo}@#{@branch}: #{e.message}"
  end

  # Returns the contents-API listing for a directory, keeping only entries that
  # carry a download_url (i.e. files, not subdirectories).
  def list_directory(path)
    listing = JSON.parse(get("#{API_BASE}/repos/#{@repo}/contents/#{path}?ref=#{@branch}", raw: false))
    unless listing.is_a?(Array)
      raise Error, "Unexpected directory listing for #{path}"
    end
    listing.select { |f| f.is_a?(Hash) && f["download_url"].present? }
  rescue JSON::ParserError => e
    raise Error, "Unparseable directory listing for #{path}: #{e.message}"
  end

  # Every file under `path` at the branch, as {repo path => blob sha}, from one
  # recursive tree listing. A truncated listing raises: a sync that read part
  # of a tree would prune the rest.
  def tree_files(path)
    body = JSON.parse(get("#{API_BASE}/repos/#{@repo}/git/trees/#{@branch}?recursive=1", raw: false))
    raise Error, "Truncated tree listing for #{@repo}@#{@branch}" if body["truncated"]

    prefix = "#{path.delete_suffix("/")}/"
    Array(body["tree"]).select { |node| node["type"] == "blob" && node["path"].to_s.start_with?(prefix) }
      .to_h { |node| [node["path"], node["sha"]] }
  rescue JSON::ParserError => e
    raise Error, "Unparseable tree listing for #{@repo}@#{@branch}: #{e.message}"
  end

  # Accepts either a listing entry (Hash), an absolute download_url, or a
  # repo-relative path, and returns the file body as a String.
  def fetch_raw(target)
    url = case target
    when Hash then target["download_url"]
    when %r{\Ahttps?://} then target
    else "#{API_BASE}/repos/#{@repo}/contents/#{target}?ref=#{@branch}"
    end
    raise Error, "No download URL for #{target.inspect}" if url.blank?

    get(url)
  end

  # GitHub's own detected SPDX license id for the repo (e.g. "MIT",
  # "Apache-2.0") via GET /repos/{repo}/license — the same Licensee detection
  # shown on the repo page. Returns nil when GitHub recognizes no license (a 404
  # when no LICENSE file exists, or an unrecognized "NOASSERTION") or the lookup
  # fails, so it is safe as a best-effort fallback that never aborts a sync.
  def license_spdx_id
    spdx = license_response.dig("license", "spdx_id")
    spdx.presence unless spdx == "NOASSERTION"
  rescue Error, JSON::ParserError => e
    Rails.logger.info("GithubRepoFetcher: no detectable license for #{@repo}: #{e.message}")
    nil
  end

  # What a mirror's license field should say, or nil. The SPDX id when GitHub
  # recognizes the license, and a pointer at the file when it does not: a 200
  # with "NOASSERTION" still names the file — a hand-written LICENSE.md, say —
  # and "See LICENSE.md" is the shape the license selector's custom slot
  # suggests and what anthropics/skills already declares in its own
  # frontmatter. Nil for a repository with no LICENSE file (404) or a failed
  # lookup, so it never aborts a sync. #license_spdx_id keeps its narrower
  # meaning for anything that needs a real SPDX id.
  def license_label
    data = license_response
    spdx = data.dig("license", "spdx_id")
    return spdx if spdx.present? && spdx != "NOASSERTION"

    file = data["name"].presence
    file && "See #{file}"
  rescue Error, JSON::ParserError => e
    Rails.logger.info("GithubRepoFetcher: no detectable license for #{@repo}: #{e.message}")
    nil
  end

  private

  # GET /repos/{repo}/license, parsed. Raises Error on a 404 like every other
  # miss, which both license readers turn into nil.
  def license_response
    JSON.parse(get("#{API_BASE}/repos/#{@repo}/license", raw: false))
  end

  def get(url, raw: true)
    uri = URI.parse(url)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    http.read_timeout = READ_TIMEOUT

    request = Net::HTTP::Get.new(uri.request_uri)
    request["Accept"] = "application/vnd.github.v3#{raw ? ".raw" : "+json"}"
    request["User-Agent"] = USER_AGENT
    request["Authorization"] = "token #{@token}" if @token.present?

    response = http.request(request)
    unless response.is_a?(Net::HTTPSuccess)
      raise Error, "HTTP #{response.code}: #{response.message} for #{url}"
    end
    # Net::HTTP hands back ASCII-8BIT (binary) bodies, but GitHub serves UTF-8.
    # Relabel so downstream text ops — CSV/YAML parsing and slug transliteration —
    # don't raise "Cannot transliterate strings with ASCII-8BIT encoding".
    response.body.to_s.dup.force_encoding(Encoding::UTF_8)
  rescue Error
    raise
  rescue => e
    raise Error, "Failed to fetch from GitHub: #{e.message}"
  end
end
