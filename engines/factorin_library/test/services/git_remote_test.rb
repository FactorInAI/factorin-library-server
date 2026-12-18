# frozen_string_literal: true

require "test_helper"
require "open3"

# What a git operation authenticates as is the host's to answer
# (FactorinLibrary.config.git_token), and git itself never waits on a prompt.
# A host's own answer is tested in that host's suite.
class GitRemoteTest < ActiveSupport::TestCase
  URL = "https://github.com/acme/example"

  test "the token is whatever the host answers for the source" do
    git_source = GitSource.new(source: "github", source_url: URL)
    default = FactorinLibrary.config.git_token
    FactorinLibrary.config.git_token = ->(asked) { (asked == git_source) ? "host_answer" : nil }

    assert_equal "host_answer", GitRemote.token_for(git_source)
  ensure
    FactorinLibrary.config.git_token = default
  end

  test "a source the host answers nothing for goes unauthenticated" do
    git_source = GitSource.new(source: "github", source_url: URL)
    default = FactorinLibrary.config.git_token
    FactorinLibrary.config.git_token = ->(_asked) {}

    token = GitRemote.token_for(git_source)
    assert_nil token
    assert_equal URL, GitRemote.authenticated_url(URL, token)
    assert_equal "https://x-access-token:t0k3n@github.com/acme/example", GitRemote.authenticated_url(URL, "t0k3n")
  ensure
    FactorinLibrary.config.git_token = default
  end

  # Without a source there is nothing to fail on but GitHub's own auth error,
  # and a missing token must not read as "no repository".
  test "no source is no token and no error" do
    assert_nil GitRemote.token_for(nil)
  end

  # git asks for a username on the terminal when it needs credentials it was not
  # given. capture3 has no tty, so without this the child blocks on a prompt
  # nobody can answer and the job hangs instead of failing.
  test "git runs with terminal prompting disabled" do
    assert_equal "0", GitRemote::NO_PROMPT["GIT_TERMINAL_PROMPT"]
    assert_equal "", GitRemote::NO_PROMPT["GIT_ASKPASS"]
  end

  test "resolve_ref passes the no-prompt env to git" do
    seen = nil
    fake = lambda do |env, *cmd|
      seen = env
      ["#{"a" * 40}\trefs/heads/main\n", +"", Struct.new(:success?).new(true)]
    end

    Open3.stub(:capture3, fake) { GitRemote.resolve_ref(URL, "main") }

    assert_equal GitRemote::NO_PROMPT, seen, "git ran without GIT_TERMINAL_PROMPT=0 and could hang on a prompt"
  end

  test "run! passes the no-prompt env to git" do
    seen = nil
    fake = lambda do |env, *cmd|
      seen = env
      [+"", +"", Struct.new(:success?).new(true)]
    end

    Open3.stub(:capture3, fake) { GitRemote.run!("git", "--version") }

    assert_equal GitRemote::NO_PROMPT, seen
  end
end
