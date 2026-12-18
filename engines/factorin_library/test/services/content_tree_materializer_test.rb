# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Makes a folder's subtree match a directory on disk. The mirror sync and the
# skill ZIP upload both write through here, so one test of the diff covers
# both writers.
class ContentTreeMaterializerTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Materialized", owner: @owner)
    @folder = Folder.create!(library: @library, name: "tree")
  end

  # Lay `files` ({relative path => bytes}) out in a temp dir and materialize.
  def materialize(files, **opts)
    Dir.mktmpdir do |dir|
      files.each do |path, bytes|
        full = File.join(dir, path)
        FileUtils.mkdir_p(File.dirname(full))
        File.binwrite(full, bytes)
      end
      ContentTreeMaterializer.call(folder: @folder, directory: dir, source: "git", **opts)
    end
  end

  def item(path)
    *dirs, name = path.split("/")
    node = dirs.reduce(@folder) { |f, seg| f.children.find_by!(name: seg) }
    node.content_items.find_by(name: name)
  end

  test "creates notes for markdown and attachments for everything else, in subfolders" do
    result = materialize({"README.md" => "# Hi\n", "scripts/run.sh" => "#!/bin/sh\n", "img/logo.png" => "\x89PNG".b})

    assert_equal %w[README.md img/logo.png scripts/run.sh], result.created.sort
    assert_equal "note", item("README.md").kind
    assert_equal "attachment", item("scripts/run.sh").kind
    assert_equal "attachment", item("img/logo.png").kind
    assert_equal "git", item("README.md").current_version.source
  end

  # ── What an upstream rename costs ─────────────────────────────────────────
  #
  # A mirror prunes, so a directory that is gone has its files destroyed and the
  # empty folder pruned with them (#prune_empty_subfolders!). A rename upstream
  # is therefore a destroy plus a create, not a move: the new path gets a new
  # Folder row with a new id, and everything keyed to the old id goes with it.
  #
  # That is the whole of a mirrored skill's local metadata — none of which the
  # repository carries and none of which can be re-derived from it. Recorded
  # here because it is silent: the sync reports success and the skill comes back
  # looking intact.
  test "an upstream rename destroys the folder row, not just its path" do
    materialize({"notion-helper/SKILL.md" => "---\nname: notion-helper\n---\nBody\n"})
    skill = @folder.children.find_by!(name: "notion-helper")
    skill.update!(kind: "skill")
    old_id = skill.id

    materialize({"notion-sync/SKILL.md" => "---\nname: notion-sync\n---\nBody\n"})

    assert_nil Folder.find_by(id: old_id), "the old row is destroyed, not moved"
    assert @folder.children.active.exists?(name: "notion-sync"), "the new path is a new row"
  end

  test "an unchanged file gets no new version; a changed one does" do
    materialize({"README.md" => "# Hi\n"})
    result = materialize({"README.md" => "# Hi\n"})
    assert_not result.changed?
    assert_equal 1, item("README.md").versions.count

    result = materialize({"README.md" => "# Hello\n"})
    assert_equal ["README.md"], result.updated
    assert_equal 2, item("README.md").versions.count
  end

  test "files gone upstream are destroyed and empty subfolders pruned" do
    materialize({"README.md" => "x", "docs/guide.md" => "y"})
    result = materialize({"README.md" => "x"})

    assert_equal ["docs/guide.md"], result.deleted
    assert_nil @folder.children.find_by(name: "docs")
  end

  test "prune: false adds and updates but never destroys or prunes" do
    materialize({"README.md" => "x", "docs/guide.md" => "y"})
    result = materialize({"README.md" => "changed", "new.md" => "z"}, prune: false)

    assert_equal ["new.md"], result.created
    assert_equal ["README.md"], result.updated
    assert_empty result.deleted
    assert item("docs/guide.md")
  end

  test "dotfiles, .git, node_modules and OS droppings are ignored" do
    result = materialize({
      "README.md" => "x", ".gitignore" => "y", ".git/HEAD" => "z",
      "node_modules/x/index.js" => "j", "Thumbs.db" => "t", "__MACOSX/._README.md" => "m"
    })
    assert_equal ["README.md"], result.created
  end

  test "skill.md in any case is stored as SKILL.md" do
    materialize({"skill.md" => "---\nname: x\n---\n"})
    assert item("SKILL.md")
  end

  test "the transform is applied to markdown before comparing and writing" do
    upcase = ->(_path, bytes) { bytes.upcase }
    materialize({"README.md" => "hi\n", "run.sh" => "echo\n"}, transform: upcase)

    assert_equal "HI\n", item("README.md").current_payload["body"]
    assert_not materialize({"README.md" => "hi\n", "run.sh" => "echo\n"}, transform: upcase).changed?
  end

  test "a name that collides with a folder is a row-level error, not a failed tree" do
    Folder.create!(library: @library, parent: @folder, name: "readme.md")
    result = materialize({"README.md" => "x", "other.md" => "y"})

    assert_equal ["other.md"], result.created
    assert result.errors.key?("README.md")
  end

  test "writes go through even though the folder is a mirror" do
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/tree", default_branch: "main")
    assert @folder.reload.contents_mirrored?
    assert_equal ["README.md"], materialize({"README.md" => "x"}).created
  end

  # ── The name a folder has, against the name a path spells ───────────────────
  #
  # Becoming a skill kebab-cases the folder. The directory on disk keeps its own
  # spelling, so without this the file below would look new every time: created
  # in a second folder, and pruned out of the one it was in.

  test "a directory whose folder became a skill is recognized under the name it took" do
    skill = Folder.create!(library: @library, parent: @folder, name: "my-skill")
    NoteManager.create!(library: @library, folder: skill, name: "SKILL.md",
      user: @owner, body: "---\nname: my-skill\ndescription: It.\n---\nBody\n", source: "git")
    FolderManager.convert_to_skill!(folder_id: skill.id)

    result = materialize({"My Skill/SKILL.md" => "---\nname: my-skill\ndescription: It.\n---\nBody\n"})

    assert_empty result.created
    assert_empty result.deleted
    assert_equal 1, @folder.children.active.count
  end

  # Only a skill, outside a mirror: a folder somebody made by hand that happens
  # to spell the kebab form of an incoming directory is a different folder, and
  # merging the two would file an upload somewhere it was not sent.
  test "outside a mirror a plain folder of the kebab name is left alone" do
    Folder.create!(library: @library, parent: @folder, name: "my-skill")

    # prune: false, the mode an upload runs in — a pruning pass would take the
    # empty folder this is about and say nothing about the match.
    materialize({"My Skill/notes.md" => "# Notes\n"},
      source: "upload", user: @owner, prune: false)

    # Sorted in Ruby, not by the database: "My Skill" and "my-skill" order
    # differently under different collations, and the runner's is not mine.
    assert_equal %w[My\ Skill my-skill], @folder.children.active.pluck(:name).sort
  end

  # A tree holding both spellings means both, and the exact match takes its own.
  test "both spellings in one tree stay two files" do
    skill = Folder.create!(library: @library, parent: @folder, name: "my-skill")
    NoteManager.create!(library: @library, folder: skill, name: "SKILL.md",
      user: @owner, body: "---\nname: my-skill\ndescription: It.\n---\nBody\n", source: "git")
    FolderManager.convert_to_skill!(folder_id: skill.id)

    result = materialize({
      "my-skill/SKILL.md" => "---\nname: my-skill\ndescription: Changed.\n---\nBody\n",
      "My Skill/notes.md" => "# Notes\n"
    })

    assert_equal ["My Skill/notes.md"], result.created
    assert_equal ["my-skill/SKILL.md"], result.updated
  end

  test "os_noise? names what the tree walk skips" do
    assert ContentTreeMaterializer.os_noise?(".DS_Store")
    assert ContentTreeMaterializer.os_noise?("a/.git/config")
    assert ContentTreeMaterializer.os_noise?("a/Thumbs.db")
    assert_not ContentTreeMaterializer.os_noise?("skills/web-perf/SKILL.md")
  end

  test "a whole file replaces frontmatter an earlier write split off beside the body" do
    materialize({"notes.md" => "# Hi\n"})
    NoteManager.update!(item_id: item("notes.md").id, user: @owner, body: "# Hi\n", user_frontmatter: {"description" => "old"})

    materialize({"notes.md" => "---\ndescription: new\n---\n# Hi\n"})

    payload = item("notes.md").current_payload
    assert_nil payload["user_frontmatter"]
    assert_equal({"description" => "new"}, item("notes.md").to_facade.frontmatter)
  end
end
