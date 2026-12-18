require "test_helper"

# A git source's own parsing and bookkeeping. What a host adds to a source
# through the :git_source load hook is tested in that host's suite.
class GitSourceTest < ActiveSupport::TestCase
  test "github_slug parses owner/repo from the source_url" do
    gs = GitSource.new(source: "github", source_url: "https://github.com/cloudflare/skills")
    assert_equal "cloudflare/skills", gs.github_slug

    gs.source_url = "https://github.com/maizzle/framework.git"
    assert_equal "maizzle/framework", gs.github_slug
  end

  test "github_slug is nil for a local (non-github) source" do
    assert_nil GitSource.new(source: "local").github_slug
  end
end

class GitSourceMirrorTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Mirror Library", owner: create_user!("owner"))
    @folder = create_folder!(library: @library, name: "vendor")
  end

  def build(**attrs)
    GitSource.new({sourceable: @folder, source: "github",
                   source_url: "https://github.com/cloudflare/skills", default_branch: "main"}.merge(attrs))
  end

  test "ref is the name default_branch answers to for a mirror" do
    gs = build(default_branch: "v1.2.0")
    assert_equal "v1.2.0", gs.ref
    gs.ref = "main"
    assert_equal "main", gs.default_branch
  end

  test "a ref may be a branch, a tag or a commit" do
    assert build(default_branch: "release/2026-09").valid?
    assert build(default_branch: "v1.0.0").valid?
    assert build(default_branch: "a" * 40).valid?
    assert_not build(default_branch: "no spaces").valid?
  end

  test "subtree_path normalizes the source_path, nil for the root" do
    assert_nil build(source_path: nil).subtree_path
    assert_nil build(source_path: " / ").subtree_path
    assert_equal "skills/web-perf", build(source_path: "/skills/web-perf/").subtree_path
  end

  test "github_tree_url deep-links to the ref and subtree" do
    assert_equal "https://github.com/cloudflare/skills/tree/main", build.github_tree_url
    assert_equal "https://github.com/cloudflare/skills/tree/v1/skills",
      build(source_url: "https://github.com/cloudflare/skills.git", default_branch: "v1", source_path: "skills").github_tree_url
    assert_nil GitSource.new(source: "local").github_tree_url
  end

  test "record_sync! stamps the commit and the time together" do
    folder = create_folder!(library: @library, name: "m")
    gs = folder.create_git_source!(source: "github", source_url: "https://github.com/org/m", default_branch: "main")
    assert_not gs.synced?
    assert_nil gs.short_head_commit_sha

    gs.record_sync!("c" * 40)
    assert gs.synced?
    assert_equal "ccccccc", gs.short_head_commit_sha
    assert_in_delta Time.current, gs.synced_at, 5
  end

  test "head_commit_sha must look like a commit" do
    assert_not build(head_commit_sha: "zz").valid?
  end
end
