# frozen_string_literal: true

require "open3"

# The git plumbing a mirror's sync needs and nothing it owns: what a source
# authenticates as, what a ref resolves to, and a shallow clone. The sync keeps
# its own idea of what to do with the clone.
module GitRemote
  class Error < StandardError; end

  SAFE_REF_RE = /\A[a-zA-Z0-9._\-\/]+\z/

  module_function

  # A branch, tag or commit SHA, validated the way the GitSource column is.
  def assert_safe_ref!(ref)
    raise Error, "Invalid ref: #{ref.inspect}" unless ref.to_s.match?(SAFE_REF_RE)
    ref
  end

  def sha?(ref) = ref.to_s.match?(/\A\h{7,64}\z/)

  # The token a git operation on `git_source` authenticates as, or nil to go
  # anonymously. The host answers it (FactorinLibrary.config.git_token); a host
  # that sets nothing answers with GH_TOKEN. Asked once per sync and passed to
  # each call below, so a credential that refreshes is refreshed once.
  #
  # `source_url` is validated for URL shape only and nothing checks a
  # repository's visibility, so whatever this answers is lent to a URL a
  # person typed. A host must answer with a token that reads nothing that
  # person may not: the source's own credential, or one that reads public
  # repositories only. A token that reads private repositories, lent to every
  # mirror, lets anyone materialize any of them into their library.
  def token_for(git_source)
    return nil if git_source.nil?

    FactorinLibrary.config.git_token.call(git_source).presence
  end

  # The token as the password of the user `x-access-token`, the form GitHub
  # documents for an installation token and accepts for every other kind.
  def authenticated_url(github_url, token)
    return github_url.to_s if token.blank?

    github_url.to_s.gsub("https://github.com/", "https://x-access-token:#{token}@github.com/")
  end

  # git writes the remote URL into its own error text, and that URL carries
  # whatever token authenticated it. None belongs in a log line, so every
  # message out of here is scrubbed: of the token given, and of every token the
  # host names (FactorinLibrary.config.redact_tokens) whether or not it
  # authenticated here. A redactor that removes only
  # the tokens it expects is one code path away from being wrong, and the extra
  # gsub costs nothing.
  def redact(text, token = nil)
    secrets = [token.presence, *FactorinLibrary.config.redact_tokens.call]
    secrets.compact.uniq.reduce(text.to_s) { |out, secret| out.gsub(secret, "[REDACTED]") }
  end

  # Git asks for a username on the terminal when a repository needs credentials
  # it was not given. Under capture3 there is no tty to ask, so the child waits
  # on a prompt nobody can answer and the job hangs instead of failing. Every
  # git call below runs with this env for that reason.
  NO_PROMPT = {"GIT_TERMINAL_PROMPT" => "0", "GIT_ASKPASS" => "", "GCM_INTERACTIVE" => "never"}.freeze

  # The commit `ref` names right now. A SHA names itself; a branch or tag is
  # asked of the remote, which is one round trip and no clone — the check that
  # makes a nightly sync of a quiet repository free.
  def resolve_ref(github_url, ref, token: nil)
    assert_safe_ref!(ref)
    return ref if sha?(ref)

    auth_url = authenticated_url(github_url, token)
    stdout, stderr, status = Open3.capture3(NO_PROMPT, "git", "ls-remote", auth_url, "refs/heads/#{ref}", "refs/tags/#{ref}")
    raise Error, "Failed to access GitHub repository: #{redact(stderr, token)}" unless status.success?

    line = stdout.lines.map(&:strip).reject(&:empty?).first
    raise Error, "Ref '#{ref}' not found in remote repository" if line.nil?

    line.split("\t").first
  end

  # A clone of `ref` into `path`, whose working tree is the tree at that
  # commit. Depth 1 by default. With `history:` it holds every commit before
  # it too, without their file contents (a blobless clone,
  # `--filter=blob:none`), which is what .file_dates reads a path's first and
  # last commit from; a mirror needs that once, on its first sync. A SHA
  # cannot be cloned by name, so it is fetched into an empty repository
  # instead.
  def clone_ref(github_url, ref, path, token: nil, history: false)
    assert_safe_ref!(ref)
    auth_url = authenticated_url(github_url, token)
    depth = history ? ["--filter=blob:none"] : ["--depth", "1"]

    if sha?(ref)
      run!("git", "init", "-q", path, token: token)
      run!("git", "-C", path, "fetch", "-q", *depth, auth_url, ref, token: token)
      run!("git", "-C", path, "checkout", "-q", "FETCH_HEAD", token: token)
    else
      run!("git", "clone", "-q", *depth, "--single-branch", "--branch", ref, auth_url, path, token: token)
    end
    path
  end

  # When the clone at `path` was committed at its head, or nil for a
  # directory git cannot read one from.
  def head_time(path)
    stdout, _, status = Open3.capture3(NO_PROMPT, "git", "-C", path, "log", "-1", "--format=%at")
    return nil unless status.success? && stdout.strip.present?

    WrittenAt.clean(Time.at(stdout.strip.to_i).utc)
  end

  # When each file under `subtree` (nil for the whole repository) of the
  # clone at `path` was written, by its history: {path relative to the
  # subtree => WrittenAt::Dates}, the first commit to touch the path and the
  # last. One `git log` over the clone, newest first, with no renames
  # followed, so a file moved is written when it was moved. Empty for a
  # directory git cannot read a history from.
  def file_dates(path, subtree = nil)
    prefix = subtree.present? ? "#{subtree.delete_suffix("/")}/" : ""
    stdout, _, status = Open3.capture3(NO_PROMPT, "git", "-C", path, "-c", "core.quotePath=false",
      "log", "--format=%x01%at", "--name-only", "--no-renames", "--", prefix.presence || ".")
    return {} unless status.success?

    dates = {}
    at = nil
    stdout.each_line(chomp: true) do |line|
      next if line.empty?
      next at = Time.at(line.delete_prefix("\x01").to_i).utc if line.start_with?("\x01")

      name = unquote(line)
      next unless name&.start_with?(prefix) && at

      relative = name.delete_prefix(prefix)
      last = dates[relative]&.last || at
      dates[relative] = WrittenAt::Dates.new(first: WrittenAt.clean(at), last: WrittenAt.clean(last))
    end
    dates
  end

  # The escapes git writes in a C-quoted path, besides an octal byte.
  C_ESCAPES = {
    "a" => "\a", "b" => "\b", "t" => "\t", "n" => "\n", "v" => "\v", "f" => "\f", "r" => "\r", '"' => '"', "\\" => "\\"
  }.freeze

  # A path as git prints it: as it is, or C-quoted where it holds a
  # character git will not print bare (a control character, or with
  # core.quotePath any byte past ASCII, as `\303\251`). Nil for one that is
  # not UTF-8 once unquoted.
  def unquote(name)
    return name unless name.length > 1 && name.start_with?('"') && name.end_with?('"')

    bytes = name[1..-2].b.gsub(/\\([0-7]{3}|.)/n) do
      escape = Regexp.last_match(1)
      (escape.length == 3) ? escape.to_i(8).chr : C_ESCAPES.fetch(escape, escape).b
    end
    path = bytes.force_encoding(Encoding::UTF_8)
    path.valid_encoding? ? path : nil
  end

  # `token` only so it can be scrubbed from the failure — the command is
  # already built by the caller.
  def run!(*cmd, token: nil)
    _, stderr, status = Open3.capture3(NO_PROMPT, *cmd)
    return if status.success?

    detail = redact(stderr, token).strip.presence || cmd.first(3).join(" ")
    raise Error, "git failed: #{detail}"
  end
end
