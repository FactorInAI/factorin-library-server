# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The mirror sync, with git itself stubbed out: resolve_ref answers a commit
# and clone_ref lays the "repository" out from a hash of files. Everything
# after the clone — the diff, skill discovery, versions — runs for real. The
# license lookup is stood in for at GithubRepoFetcher, since no host's tests go
# out to GitHub.
#
# Skill discovery still converts and versions through FolderManager,
# SkillVersioner and SkillIndexer, so a case whose repository holds a
# SKILL.md waits on them.
class FolderGitSyncerTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  SHA_A = "a" * 40
  SHA_B = "b" * 40

  # What GithubRepoFetcher.new answers in these tests: a repository GitHub
  # recognizes no license for, as a 404 reads.
  NoLicense = Struct.new(:license_label)

  setup do
    @library = create_library!(name: "Mirrors", owner: create_user!("owner"))
    @mirror = Folder.create!(library: @library, name: "cloudflare-skills")
    @mirror.create_git_source!(source: "github", source_url: "https://github.com/cloudflare/skills", default_branch: "main")
  end

  def skill_md(name, body = "Do the thing.")
    "---\nname: #{name}\ndescription: #{name} skill\n---\n\n#{body}\n"
  end

  # A repository in the shape pro users publish: a README beside a skills/
  # tree, with one skill two levels down.
  def three_skills
    {
      "README.md" => "# Skills\n",
      "skills/web-perf/SKILL.md" => skill_md("web-perf"),
      "skills/web-perf/references/checklist.md" => "- ttfb\n",
      "skills/workers/SKILL.md" => skill_md("workers"),
      "skills/engineering/tdd/SKILL.md" => skill_md("tdd")
    }
  end

  # Run sync! against `files` as the tree at `sha`. `clones` counts clones,
  # and `histories` collects whether each took the history. `dates` is what
  # its history says (GitRemote.file_dates) and `head_time` when its head was
  # committed (GitRemote.head_time).
  def sync(files, sha:, force: false, history: false, clones: nil, histories: nil, dates: {}, head_time: nil)
    clone = lambda do |_url, _ref, path, token: nil, history: false|
      clones << sha if clones
      histories << history if histories
      files.each do |rel, bytes|
        full = File.join(path, rel)
        FileUtils.mkdir_p(File.dirname(full))
        File.binwrite(full, bytes)
      end
    end
    GitRemote.stub(:resolve_ref, sha) do
      GitRemote.stub(:clone_ref, clone) do
        GitRemote.stub(:file_dates, dates) do
          GitRemote.stub(:head_time, head_time) do
            GithubRepoFetcher.stub(:new, NoLicense.new(nil)) do
              FolderGitSyncer.sync!(@mirror, force: force, history: history)
            end
          end
        end
      end
    end
    @mirror.reload
  end

  def item_at(name)
    ContentItem.active.find_by!(library: @library, name: name)
  end

  # A mirror's first sync reads its history; every later one is a depth-1
  # clone, and what it writes was written when its head was committed.
  test "the first sync dates each file by its history, and a later one by its head" do
    first = Time.utc(2021, 3, 4)
    changed = Time.utc(2023, 8, 9)
    head = Time.utc(2024, 1, 2)
    histories = []
    files = {"README.md" => "# Skills\n", "notes/plan.md" => "Plan\n"}
    dates = {"README.md" => WrittenAt::Dates.new(first: first, last: changed), "notes/plan.md" => WrittenAt::Dates.at(first)}

    sync(files, sha: SHA_A, histories: histories, dates: dates, head_time: head)
    readme = item_at("README.md")
    assert_equal first, readme.written_at
    assert_equal changed, readme.current_version.written_at
    assert_equal first, item_at("plan.md").written_at

    sync(files.merge("README.md" => "# Skills, again\n"), sha: SHA_B, histories: histories, dates: dates, head_time: head)
    assert_equal [true, false], histories
    readme.reload
    assert_equal first, readme.written_at, "a rewrite leaves when the file was first written"
    assert_equal head, readme.current_version.written_at
    assert_equal first, item_at("plan.md").current_version.written_at, "an unchanged file keeps its version"
  end

  # A mirror synced before its rows kept a date: syncing its unchanged tree
  # again with its history (mirrors:dates) dates what it holds, its files
  # and the versions the sync wrote, and writes no version.
  test "an unchanged tree read with its history dates the rows that had none" do
    files = {"README.md" => "# Skills\n", "dated.md" => "---\nupdated: 2022-01-02\n---\nDated.\n"}
    sync(files, sha: SHA_A)
    readme = item_at("README.md")
    readme.update_columns(written_at: nil)
    readme.current_version.update_columns(written_at: nil)
    dated = item_at("dated.md")
    first = Time.utc(2020, 5, 6)
    last = Time.utc(2021, 3, 4)
    history = {"README.md" => WrittenAt::Dates.new(first: first, last: last), "dated.md" => WrittenAt::Dates.new(first: first, last: last)}

    assert_no_difference -> { ContentVersion.count } do
      sync(files, sha: SHA_A, force: true, history: true, dates: history)
    end
    assert_equal first, readme.reload.written_at
    assert_equal last, readme.current_version.written_at
    assert_equal Time.utc(2022, 1, 2), dated.reload.current_version.written_at, "the date the file states stands"
  end

  # The dating pass moves no mirror: one whose ref has gone on since its last
  # sync is read at the commit it reflects, and nothing it holds changes,
  # nor when it was last synced.
  test "a sync asked for its history reads the commit the mirror reflects, not its ref's head" do
    files = {"README.md" => "# Skills\n"}
    sync(files, sha: SHA_A)
    synced_at = 3.months.ago.change(usec: 0)
    @mirror.git_source.update_columns(synced_at: synced_at)
    cloned = []
    clone = lambda do |_url, ref, path, token: nil, history: false|
      cloned << ref
      FileUtils.mkdir_p(path)
      File.binwrite(File.join(path, "README.md"), "# Skills\n")
    end

    assert_no_difference -> { ContentVersion.count } do
      GitRemote.stub(:resolve_ref, ->(*) { flunk "the ref is not resolved" }) do
        GitRemote.stub(:clone_ref, clone) do
          GitRemote.stub(:file_dates, {}) do
            GithubRepoFetcher.stub(:new, NoLicense.new(nil)) do
              FolderGitSyncer.sync!(@mirror, force: true, history: true)
            end
          end
        end
      end
    end
    assert_equal [SHA_A], cloned
    assert_equal SHA_A, @mirror.git_source.reload.head_commit_sha
    assert_equal synced_at, @mirror.git_source.synced_at, "the dating pass is not a sync"
  end

  def skill_paths
    Folder.skills.where(library: @library).where("path LIKE ?", "#{@mirror.path}%").order(:path).pluck(:path)
  end

  test "a sync that changes files is one event in the library's activity, and one that changes none is not" do
    assert_difference -> { LibraryEvent.where(folder: @mirror, action: "synced", source: "git").count }, 1 do
      sync(three_skills, sha: SHA_A)
    end
    assert_no_difference -> { LibraryEvent.count } do
      sync(three_skills, sha: SHA_B)
    end
  end

  # A single-skill repository in a mirror the person did not name in
  # kebab-case. Discovery renames the folder as it converts it — the
  # AgentSkills name format — so the version recording has to ask for the
  # skills by the renamed folder, not the folder object from before, which
  # matches on a path that no longer exists. Otherwise no version is written
  # while the sync still reports success, and the skill sits with an empty
  # ledger.
  ["solo-skill", "Solo Skill", "SoloSkill"].each do |typed|
    test "a single-skill mirror the person named #{typed.inspect} records its first version" do
      mirror = Folder.create!(library: @library, name: typed)
      mirror.create_git_source!(source: "github",
        source_url: "https://github.com/org/solo", default_branch: "main")

      clone = lambda do |_url, _ref, path, token: nil, **|
        FileUtils.mkdir_p(path)
        File.binwrite(File.join(path, "SKILL.md"), skill_md("solo"))
        File.binwrite(File.join(path, "README.md"), "# solo\n")
      end
      GitRemote.stub(:resolve_ref, SHA_A) do
        GitRemote.stub(:clone_ref, clone) do
          GithubRepoFetcher.stub(:new, NoLicense.new(nil)) { FolderGitSyncer.sync!(mirror) }
        end
      end

      folder = Folder.find(mirror.id)
      assert folder.skill?, "the root became the skill"
      assert_equal 1, folder.skill_versions.count, "one version, whatever the folder was called"
      version = folder.skill_versions.sole
      assert_equal "git", version.source
      assert_equal SHA_A, version.git_head_commit_sha
      assert_equal 2, version.manifest.size
    end
  end

  # The post-condition, not the cause. Whatever drops a skill between discovery
  # and the ledger — the rename above, a conversion discovery logged and carried
  # past, something not yet invented — the sync records what is missing rather
  # than reporting success over a blank history.
  test "a skill left without a version is recorded anyway, and said so" do
    sync(three_skills, sha: SHA_A)
    orphan = Folder.active.skills.find_by(library: @library, name: "web-perf")
    orphan.skill_versions.destroy_all
    assert_equal 0, orphan.skill_versions.count

    # Discovery hands back nothing, which is exactly the shape of what this
    # guards: the list the sync versions from is not the whole truth.
    logged = []
    Rails.logger.stub(:error, ->(message) { logged << message }) do
      SkillDiscovery.stub(:discover!, Folder.none) do
        sync(three_skills, sha: SHA_B)
      end
    end

    assert_equal 1, orphan.reload.skill_versions.count, "the sweep recorded it"
    assert_equal "git", orphan.skill_versions.sole.source
    assert(logged.any? { |m| m.include?("had no version after discovery") },
      "and complained at error level: #{logged.inspect}")
  end

  test "a repository with three skills syncs into one folder with three skill descendants" do
    sync(three_skills, sha: SHA_A)

    assert_equal %w[cloudflare-skills/skills/engineering/tdd cloudflare-skills/skills/web-perf cloudflare-skills/skills/workers], skill_paths
    assert_not @mirror.skill?
    assert_equal "note", @mirror.content_items.find_by!(name: "README.md").kind
    assert_equal SHA_A, @mirror.git_source.head_commit_sha
    assert @mirror.git_source.synced_at.present?
    assert_not @mirror.git_source.is_syncing?

    web_perf = Folder.find_by!(library: @library, path: "cloudflare-skills/skills/web-perf")
    assert_equal SkillIndex.find_by(folder: web_perf).name, "web-perf"
    assert_equal 1, web_perf.current_skill_version.version_number
    assert_equal SHA_A, web_perf.current_skill_version.git_head_commit_sha
    assert_equal "git", web_perf.current_skill_version.source
    assert_equal %w[SKILL.md references/checklist.md], web_perf.current_skill_version.paths
  end

  test "the same commit again is a no-op: no clone, no versions" do
    clones = []
    sync(three_skills, sha: SHA_A, clones: clones)
    sync(three_skills, sha: SHA_A, clones: clones)

    assert_equal [SHA_A], clones
    assert_equal 3, SkillVersion.joins(:folder).where(folders: {library_id: @library.id}).count
  end

  # A plain tree: the point is the clone, not what is in it.
  test "force syncs the same commit anyway" do
    clones = []
    sync({"README.md" => "# hi\n"}, sha: SHA_A, clones: clones)
    sync({"README.md" => "# hi\n"}, sha: SHA_A, clones: clones, force: true)
    assert_equal [SHA_A, SHA_A], clones
  end

  test "a commit touching one skill bumps only that skill's version and restamps the rest" do
    sync(three_skills, sha: SHA_A)
    changed = three_skills.merge("skills/workers/SKILL.md" => skill_md("workers", "Changed."))
    sync(changed, sha: SHA_B)

    workers = Folder.find_by!(library: @library, path: "cloudflare-skills/skills/workers")
    web_perf = Folder.find_by!(library: @library, path: "cloudflare-skills/skills/web-perf")
    assert_equal 2, workers.current_skill_version.version_number
    assert_equal 1, web_perf.current_skill_version.version_number
    assert_equal SHA_B, web_perf.current_skill_version.git_head_commit_sha
  end

  # Becoming a skill renames the folder — kebab-case is the AgentSkills name
  # format — and the sync reads the repository's own spelling again on the
  # next commit. Matching a subfolder on the stored name alone,
  # "My Skill/SKILL.md" would arrive as a path nothing had: a second folder
  # created, and the converted one, then holding a file the tree no longer
  # claimed, pruned. Every sync, forever, for a repository that never changed.
  test "a directory the repository does not spell in kebab-case syncs once, not every time" do
    files = {"My Skill/SKILL.md" => skill_md("my-skill")}
    sync(files, sha: SHA_A)
    skill = Folder.active.find_by!(library: @library, path: "cloudflare-skills/my-skill")
    manifest = skill.content_items.active.find_by!(name: "SKILL.md")

    sync(files, sha: SHA_B)

    assert_equal ["cloudflare-skills/my-skill"], skill_paths
    assert_equal 1, @mirror.children.active.count, "one folder, not one per sync"
    assert_equal manifest.id, skill.content_items.active.sole.id, "the same file, not a replacement"
    assert_equal 1, manifest.reload.content_versions.count
    assert_equal 1, skill.skill_versions.count
  end

  # A revert leaves the kebab-case name behind — nothing renames a folder back —
  # so the sync after it is the one that would duplicate the folder again.
  # Under a mirror there is nothing local either spelling could mean, which is
  # what lets the match hold once the folder is no longer a skill.
  test "a directory whose skill was reverted still syncs into the folder it became" do
    sync({"My Skill/SKILL.md" => skill_md("my-skill")}, sha: SHA_A)
    skill = Folder.active.find_by!(library: @library, path: "cloudflare-skills/my-skill")

    sync({"My Skill/notes.md" => "# Notes\n"}, sha: SHA_B)
    assert_not skill.reload.skill?, "the manifest is gone, so it is a folder again"

    sync({"My Skill/notes.md" => "# Notes\n"}, sha: "c" * 40)

    assert_equal 1, @mirror.children.active.count, "one folder, not one per sync"
    assert_equal "my-skill", @mirror.children.active.sole.name
    assert_equal 1, skill.content_items.active.sole.content_versions.count
  end

  test "a SKILL.md added upstream makes a skill on the next sync; removing it reverts the folder" do
    sync(three_skills, sha: SHA_A)
    with_new = three_skills.merge("skills/dns/SKILL.md" => skill_md("dns"))
    sync(with_new, sha: SHA_B)
    assert_includes skill_paths, "cloudflare-skills/skills/dns"

    without_web_perf = with_new.except("skills/web-perf/SKILL.md")
    sync(without_web_perf, sha: "c" * 40)
    web_perf = Folder.find_by!(library: @library, path: "cloudflare-skills/skills/web-perf")
    assert_not web_perf.skill?
    assert_nil SkillIndex.find_by(folder: web_perf)
    assert web_perf.content_items.exists?(name: "checklist.md") || web_perf.children.exists?(name: "references")
  end

  test "a single-skill repository makes the mirror itself the skill" do
    sync({"SKILL.md" => skill_md("cloudflare-skills"), "references/notes.md" => "n\n"}, sha: SHA_A)

    assert @mirror.skill?
    assert @mirror.mirror?
    assert_equal ["cloudflare-skills"], skill_paths
    assert_equal 1, @mirror.current_skill_version.version_number
    assert_includes Skill.load(@mirror.id).tree["SKILL.md"], "name: cloudflare-skills"
  end

  test "source_path narrows the mirror to a subtree" do
    @mirror.git_source.update!(source_path: "skills/web-perf")
    sync(three_skills, sha: SHA_A)

    assert @mirror.skill?
    assert_equal ["cloudflare-skills"], skill_paths
    assert_nil @mirror.content_items.find_by(name: "README.md")
  end

  test "a source_path missing from the repository is a sync error and clears is_syncing" do
    @mirror.git_source.update!(source_path: "nope")
    assert_raises(FolderGitSyncer::GitSyncError) { sync(three_skills, sha: SHA_A) }
    assert_not @mirror.reload.git_source.is_syncing?
    assert_nil @mirror.git_source.head_commit_sha
  end

  test "a git failure is reported as a GitSyncError" do
    GitRemote.stub(:resolve_ref, ->(*) { raise GitRemote::Error, "no such ref" }) do
      error = assert_raises(FolderGitSyncer::GitSyncError) { FolderGitSyncer.sync!(@mirror) }
      assert_match(/no such ref/, error.message)
    end
    assert_not @mirror.reload.git_source.is_syncing?
  end

  test "a plain folder is not a mirror and cannot be synced" do
    plain = Folder.create!(library: @library, name: "Tasks")
    assert_raises(ArgumentError) { FolderGitSyncer.sync!(plain) }
  end

  test "the sync records versions itself and does not queue the local-write job" do
    clear_enqueued_jobs
    assert_no_enqueued_jobs(only: RecordSkillVersionJob) do
      sync(three_skills, sha: SHA_A)
    end
  end
end
