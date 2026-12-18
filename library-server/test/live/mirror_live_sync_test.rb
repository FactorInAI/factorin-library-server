require "test_helper"

# A mirror synced from GitHub for real, authenticated with GH_TOKEN, the token
# this server reads when nothing else is set (FactorinLibrary.config.git_token).
# Everything else in the suite stands git and GitHub in (MirrorSyncTest); this
# is the one test that reaches them, so it runs only where CI asks for it
# (FACTORIN_LIVE_MIRROR), with outbound connections still refused to every
# host but GitHub's API (FACTORIN_TEST_OUTBOUND_HOSTS). Git runs as a process
# of its own, the sync's clone, which is the one other way out the server takes.
class MirrorLiveSyncTest < ActiveSupport::TestCase
  # FactorIn's own, kept for this test: a README and an MIT license on main.
  REPOSITORY = "https://github.com/FactorInAI/factorin-mirror-fixture"
  BRANCH = "main"
  TOKEN_VARIABLE = "GH_TOKEN"

  setup do
    skip "a live sync runs only where FACTORIN_LIVE_MIRROR is set (CI's library-server job)" if ENV["FACTORIN_LIVE_MIRROR"].blank?
    assert ENV[TOKEN_VARIABLE].present?, "the live sync authenticates with #{TOKEN_VARIABLE}"

    owner = create_user!("owner")
    @library = create_library!(name: "Mirrors", owner: owner)
  end

  test "a public repository syncs with the server's token, and nothing else is reached" do
    mirror = create_folder!(library: @library, name: "mirror-fixture")
    mirror.create_git_source!(source: "github", source_url: REPOSITORY, default_branch: BRANCH)
    assert_equal ENV[TOKEN_VARIABLE], GitRemote.token_for(mirror.git_source), "the server's own token is #{TOKEN_VARIABLE}"

    FolderGitSyncer.sync!(mirror)

    mirror.reload
    assert_match(/\A\h{40}\z/, mirror.git_source.head_commit_sha)
    assert mirror.content_items.where("name LIKE ?", "README%").exists?, "the repository's README is in the mirror"
    assert_equal "MIT", mirror.license, "GitHub's detected license is the mirror's"
    assert_raises(NoOutbound::Refused) { Net::HTTP.get(URI("http://example.com/")) }
  end
end
