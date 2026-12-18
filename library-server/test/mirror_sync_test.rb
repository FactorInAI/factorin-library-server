require "test_helper"

# A mirror syncs through the engine's FolderGitSyncer, and authenticates with the token this host answers
# (FactorinLibrary.config.git_token) rather than a credential: there is no
# Credential here to load. Git and GitHub are stood in for, since this host
# runs offline: the ref resolves to a commit and the clone lays the
# "repository" out from a hash of files. Everything after the clone runs.
class MirrorSyncTest < ActiveSupport::TestCase
  SHA = "c" * 40
  TOKEN = "public-read-token"

  FILES = {
    "README.md" => "# Skills\n",
    "guides/intro.md" => "Start here.\n"
  }.freeze

  License = Struct.new(:license_label)

  setup do
    @default_token = FactorinLibrary.config.git_token
    @asked = []
    FactorinLibrary.config.git_token = lambda do |git_source|
      @asked << git_source
      TOKEN
    end

    owner = create_login!(email: "owner-#{SecureRandom.hex(4)}@example.com")
    @library = Library.create!(name: "Field notes", creator: owner)
  end

  teardown { FactorinLibrary.config.git_token = @default_token }

  test "a public mirror syncs with the host's token and no credential loaded" do
    mirror = Folder.create!(library: @library, name: "skills")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/skills", default_branch: "main")
    assert mirror.mirror?

    tokens = sync(mirror)

    mirror.reload
    assert_equal SHA, mirror.git_source.head_commit_sha
    assert_equal "MIT", mirror.license
    assert_equal "# Skills\n", mirror.content_items.find_by!(name: "README.md").current_payload["body"]
    guides = mirror.children.find_by!(name: "guides")
    assert_equal "Start here.\n", guides.content_items.find_by!(name: "intro.md").current_payload["body"]
    assert guides.in_mirror?

    assert_equal [mirror.git_source], @asked, "the token is asked of the host once per sync"
    assert_equal({resolve_ref: TOKEN, license: TOKEN, clone_shallow: TOKEN}, tokens)
    assert_nil defined?(Credential), "this host has no credential model"
    assert_nil GitSource.reflect_on_association(:git_host_credential)
  end

  test "an unchanged ref is a no-op" do
    mirror = Folder.create!(library: @library, name: "skills")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/skills", default_branch: "main")
    sync(mirror)

    tokens = sync(mirror)

    assert_equal({resolve_ref: TOKEN}, tokens, "a quiet repository is not cloned again")
  end

  private

  # Runs the sync with git and the license lookup stood in for, and answers
  # the token each of them was handed.
  def sync(mirror)
    tokens = {}
    resolve = lambda do |_url, _ref, token: nil|
      tokens[:resolve_ref] = token
      SHA
    end
    clone = lambda do |_url, _ref, path, token: nil|
      tokens[:clone_shallow] = token
      FILES.each do |relative, bytes|
        full = File.join(path, relative)
        FileUtils.mkdir_p(File.dirname(full))
        File.binwrite(full, bytes)
      end
      path
    end
    fetcher = lambda do |_slug, token: nil, **|
      tokens[:license] = token
      License.new("MIT")
    end

    replacing(GitRemote, :resolve_ref, resolve) do
      replacing(GitRemote, :clone_shallow, clone) do
        replacing(GithubRepoFetcher, :new, fetcher) { FolderGitSyncer.sync!(mirror) }
      end
    end
    tokens
  end

  # This host bundles no mocking library, so a stand-in is a singleton method
  # put back afterwards.
  def replacing(object, name, implementation)
    original = object.method(name)
    object.define_singleton_method(name, &implementation)
    yield
  ensure
    object.define_singleton_method(name, original)
  end
end
