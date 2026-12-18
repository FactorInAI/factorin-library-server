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

  # A depth-1 clone of `ref` into `path`. A SHA cannot be cloned shallowly by
  # name, so it is fetched into an empty repository instead; either way the
  # working tree at `path` is the tree at that commit.
  def clone_shallow(github_url, ref, path, token: nil)
    assert_safe_ref!(ref)
    auth_url = authenticated_url(github_url, token)

    if sha?(ref)
      run!("git", "init", "-q", path, token: token)
      run!("git", "-C", path, "fetch", "-q", "--depth", "1", auth_url, ref, token: token)
      run!("git", "-C", path, "checkout", "-q", "FETCH_HEAD", token: token)
    else
      run!("git", "clone", "-q", "--depth", "1", "--branch", ref, auth_url, path, token: token)
    end
    path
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
