# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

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

  # A repository on disk, built here: two dated commits, one file under the
  # mirrored subdirectory touched by both, one with a space in its name and
  # one with a character git C-quotes, and one outside the subtree.
  test "file_dates reads each path's first and last commit under the subtree" do
    Dir.mktmpdir("file-dates") do |repo|
      git = lambda do |at, *args|
        env = {"GIT_AUTHOR_DATE" => at, "GIT_COMMITTER_DATE" => at}
        out, err, status = Open3.capture3(GitRemote::NO_PROMPT.merge(env), "git", "-C", repo,
          "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", *args)
        assert status.success?, "#{out}#{err}"
      end
      write = lambda do |rel, text|
        FileUtils.mkdir_p(File.dirname(File.join(repo, rel)))
        File.write(File.join(repo, rel), text)
      end

      git.call("2021-03-04T05:06:07Z", "init", "-q")
      write.call("docs/guide.md", "one\n")
      write.call("docs/two words.md", "two\n")
      write.call("README.md", "readme\n")
      git.call("2021-03-04T05:06:07Z", "add", "-A")
      git.call("2021-03-04T05:06:07Z", "commit", "-q", "-m", "first")

      write.call("docs/guide.md", "one, again\n")
      write.call("docs/caf\u00e9\tx.md", "three\n")
      git.call("2023-08-09T10:11:12Z", "add", "-A")
      git.call("2023-08-09T10:11:12Z", "commit", "-q", "-m", "second")

      first = Time.utc(2021, 3, 4, 5, 6, 7)
      second = Time.utc(2023, 8, 9, 10, 11, 12)
      dates = GitRemote.file_dates(repo, "docs")

      assert_equal ["caf\u00e9\tx.md", "guide.md", "two words.md"], dates.keys.sort
      assert_equal WrittenAt::Dates.new(first: first, last: second), dates["guide.md"]
      assert_equal WrittenAt::Dates.at(first), dates["two words.md"]
      assert_equal WrittenAt::Dates.at(second), dates["caf\u00e9\tx.md"]

      whole = GitRemote.file_dates(repo)
      assert_equal WrittenAt::Dates.at(first), whole["README.md"]
      assert_equal WrittenAt::Dates.new(first: first, last: second), whole["docs/guide.md"]
      assert_equal second, GitRemote.head_time(repo)
    end
  end

  test "file_dates and head_time know nothing of a directory that is no repository" do
    Dir.mktmpdir("no-repo") do |dir|
      assert_equal({}, GitRemote.file_dates(dir))
      assert_nil GitRemote.head_time(dir)
    end
  end
end
