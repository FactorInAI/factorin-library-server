# frozen_string_literal: true

require "test_helper"

# A skill is a Folder with kind "skill" (see Folder, Skill, SkillManager).
class SkillsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("skiller")
    @library = create_library!(name: "Skills", owner: @admin)
    @tasks = create_folder!(library: @library, name: "tasks")
    @data_analysis = create_skill!(library: @library, name: "data-analysis")
    @github_search = create_skill!(library: @library, name: "github-search")
    sign_in @admin
  end

  # Helper methods for generating URLs
  def skills_url
    library_root_url(@library.slug, kind: "skill")
  end

  def skill_url(skill)
    library_item_url(@library.slug, skill.to_param)
  end

  def new_skill_url
    library_root_url(@library.slug, mode: "new", kind: "skill")
  end

  def upload_skills_url
    library_root_url(@library.slug, mode: "upload", kind: "skill")
  end

  def edit_skill_url(skill)
    library_item_url(@library.slug, skill.to_param, mode: "edit")
  end

  def search_skills_url(options = {})
    library_root_url(@library.slug, mode: "search", kind: "skill", **options)
  end

  # Helper to create a test skill
  def create_skill(name: "Test Skill", description: "A test skill", body: nil)
    SkillManager.create!(
      library: @library,
      name: name,
      description: description,
      body: body,
      user: @admin
    )
  end

  # ── A skill that is itself the mirror ─────────────────────────────────────
  #
  # The one row where almost nothing is the person's: the name and the
  # manifest are the repository's, and the license is not. Its page offers
  # Edit, though ContentAccess reads a skill root :read_only, and its save
  # works: a readonly description that submitted itself would be refused by
  # the manager as a manifest edit.

  def mirrored_skill(license: nil)
    folder = Folder.create!(library: @library, kind: "skill", name: "mirror-skill")
    frontmatter = license ? "license: #{license}\n" : ""
    NoteManager.create!(library: @library, folder: folder, name: "SKILL.md",
      body: "---\nname: mirror-skill\ndescription: A mirrored skill\n#{frontmatter}---\nBody\n",
      user: @admin, source: "git", from_git_sync: true)
    folder.create_git_source!(source: "github",
      source_url: "https://github.com/org/mirror-skill", default_branch: "main")
    folder.reload
  end

  test "a skill that is the mirror offers Edit, for the one field that is its own" do
    folder = mirrored_skill

    get skill_url(Skill.load(folder.id))

    assert_response :success
    assert_select "a", text: "Edit", count: 1
  end

  # The row is the person's, so name, place and license are all editable; the
  # manifest is the repository's, so the description is not.
  test "its name and license are editable and its manifest is not" do
    folder = mirrored_skill

    get edit_skill_url(Skill.load(folder.id))

    assert_response :success
    assert_select "input[name=?]", "skill[license]", 1
    assert_select "input[name=?]", "skill[name]", 1
    assert_select "textarea[name=?]", "skill[description]", 0,
      "a readonly field still submits, which is what made the save fail"
  end

  # And the options menu says "Options", not "Read-only": a badge saying nothing
  # here is yours, beside a button offering to change it, is one of them lying.
  test "the options menu offers Options rather than a Read-only badge" do
    folder = mirrored_skill

    get skill_url(Skill.load(folder.id))

    assert_select "button", text: /Options/
    assert_select "button", text: /Read-only/, count: 0
  end

  test "saving the name and license at a mirrored skill root works" do
    folder = mirrored_skill

    patch skill_url(Skill.load(folder.id)),
      params: {skill: {name: "renamed-skill", license: "See LICENSE.md"}}

    assert_nil flash[:alert]
    folder.reload
    assert_equal "renamed-skill", folder.name
    assert_equal "See LICENSE.md", folder.license
  end

  # ── A skill nested inside a mirror ────────────────────────────────────────
  #
  # Everything under a mirror root is the repository's, so the row reads
  # :read_only and the form closes with it; what is the row's own (its place,
  # and what a host annotates it with) asks ContentAccess#annotatable?
  # instead, which a mirror does not close.

  def nested_mirrored_skill
    mirror = Folder.create!(library: @library, name: "mirror-repo")
    mirror.create_git_source!(source: "github",
      source_url: "https://github.com/org/mirror-repo", default_branch: "main")
    folder = Folder.create!(library: @library, kind: "skill", name: "nested-skill", parent: mirror)
    NoteManager.create!(library: @library, folder: folder, name: "SKILL.md",
      body: "---\nname: nested-skill\ndescription: A nested skill\n---\nBody\n",
      user: @admin, source: "git", from_git_sync: true)
    folder.reload
  end

  test "a skill nested in a mirror is read-only, its integrations included" do
    folder = nested_mirrored_skill
    assert folder.local_edits_forbidden?, "a nested row is the repository's"

    get edit_skill_url(Skill.load(folder.id))

    assert_response :success
    assert_select "[data-controller=?]", "skill-integration-requirements", 0,
      "requirements are its SKILL.md's, and so the repository's"
    assert_select "textarea[name=?]", "skill[description]", 0,
      "the manifest is still the repository's"
  end

  # Skill#license prefers the manifest, so a row written underneath one is
  # invisible: the person is told it saved and the field comes back saying what
  # the repository said. Refusing says so instead.
  test "a license the repository declares is refused rather than silently dropped" do
    folder = mirrored_skill(license: "MIT")

    patch skill_url(Skill.load(folder.id)), params: {skill: {license: "Apache-2.0"}}

    assert_match(/set by its repository/, flash[:alert].to_s)
    assert_nil folder.reload.license
  end

  test "resubmitting the license the repository declares is not a change" do
    folder = mirrored_skill(license: "MIT")

    patch skill_url(Skill.load(folder.id)), params: {skill: {license: "MIT"}}

    assert_nil flash[:alert]
  end

  test "shows a skill whose SKILL.md frontmatter will not parse, and says so" do
    skill = create_skill
    NoteManager.update!(item_id: skill.skill_md_item.id, body: "---\nname: pull-quote\ndescription: 'Render a pull-quote image: quote over a plate, with\n  the headshot. Optional --style tweet renders Jon's card instead.'\n---\n# Pull quote\n\nTurns a quote into an image.\n", user: @admin)

    get skill_url(skill)
    assert_response :success
    assert_includes response.body, "frontmatter isn&#39;t valid YAML"
  end

  test "should return 404 when skill not found" do
    get library_item_url(@library.slug, "nonexistent")
    assert_response :not_found
  end

  # A skill is a folder, so "Create a skill" is made on the page a folder has,
  # not the content-item form, whose facade would ask a SkillForm for a label
  # it does not have.
  test "create leads to the folder form, with the fields a skill needs" do
    get new_skill_url, params: {form: "create"}

    assert_response :success
    assert_select "form[action=?][method=post]", library_root_path(@library.slug, kind: "skill")
    assert_select "input[name='skill[name]']"
    assert_select "textarea[name='skill[description]'], input[name='skill[description]']"
    assert_select "button[type=submit]", text: "Create"
  end

  # SkillManager writes the manifest on create, so the skill you land on has a
  # SKILL.md to open rather than an empty folder.
  test "creating one from the form leaves a blank SKILL.md to edit" do
    post skills_url, params: {skill: {name: "Blank Skill", description: "Does a thing"}}

    skill = Folder.skills.find_by!(library: @library, name: "blank-skill")
    manifest = skill.content_items.find_by(name: "SKILL.md")
    assert manifest, "a new skill should have a SKILL.md"
    assert_includes manifest.current_payload["body"], "name: blank-skill"
  end

  # A skill's interstitial is the same one every kind gets: drop the folder the
  # skill lives in, author one, or mirror a repository. "Mirror from GitHub" is
  # the folder form — a mirror is a folder, and the skills inside it are found by
  # the sync.
  test "new offers the folder drop zone, the create path and the mirror form" do
    get new_skill_url

    assert_response :success
    assert_select "form[action=?]", library_root_path(@library.slug, mode: "upload", kind: "skill")
    assert_select "input[type=file][name='files[]']"
    # The directory-only input: webkitdirectory is what fills webkitRelativePath,
    # and a skill that arrives as a folder arrives through it.
    assert_select "input[type=file][webkitdirectory]"
    assert_select "form[data-upload-progress-directory-value=true]"
    assert_select "a[href=?]", library_root_path(@library.slug, mode: "new", kind: "skill", form: "create")
    assert_select "a[href=?]", library_new_folder_path(@library.slug, form: "mirror")
  end

  # Create tests
  test "should create skill" do
    assert_difference("Folder.skills.count") do
      post skills_url, params: {
        skill: {
          name: "New Skill",
          description: "A new skill",
          body: "# New Skill\n\nContent here"
        }
      }
    end

    assert_redirected_to library_item_url(@library.slug, "new-skill")
  end

  test "should create skill with minimal params" do
    post skills_url, params: {
      skill: {
        name: "Minimal Skill",
        description: "Just a description"
      }
    }

    assert_response :redirect
    skill = Skill.load_by_scope!(library: @library, path: "minimal-skill")
    assert_equal "minimal-skill", skill.name
    assert_equal "Just a description", skill.description
  end

  test "should create skill and return json" do
    post skills_url, params: {
      skill: {
        name: "JSON Skill",
        description: "A JSON skill"
      }
    }, as: :json

    assert_response :created
    json = JSON.parse(@response.body)
    assert_equal "json-skill", json["name"]
    assert_equal "A JSON skill", json["description"]
  end

  test "should not create skill without name" do
    assert_no_difference("Folder.skills.count") do
      post skills_url, params: {
        skill: {
          name: "",
          description: "No name"
        }
      }
    end

    assert_redirected_to new_skill_url
  end

  test "should not create skill without description" do
    assert_no_difference("Folder.skills.count") do
      post skills_url, params: {
        skill: {
          name: "No Description",
          description: ""
        }
      }
    end

    assert_redirected_to new_skill_url
  end

  test "should reject a name collision with an existing sibling skill" do
    create_skill(name: "Existing Skill", description: "First")

    assert_no_difference("Folder.skills.count") do
      post skills_url, params: {
        skill: {
          name: "Existing Skill",
          description: "Second"
        }
      }
    end

    assert_response :redirect
    assert_redirected_to new_skill_url
    assert_match(/already taken/, flash[:alert])
  end

  # ── The skill's page is its folder's page ─────────────────────────────────
  #
  # A skill is a folder, so its page is a folder's: the metadata it decides for
  # everything inside it. What is *not* there is
  # SKILL.md's prose — the manifest is a file in the skill and has its own page.

  test "a skill's page is the folder's, not its manifest's" do
    skill = create_skill(name: "Shown", description: "A skill")

    get library_item_url(@library.slug, skill.path)

    assert_response :success
    assert_select "form#folder_form"
    assert_select "textarea#skill_body", {count: 0},
      "the manifest's prose is edited on the manifest's own page"
    assert_select "a[href*=?]", "mode=edit"
  end

  test "the edit state carries the skill's metadata and no body editor" do
    skill = create_skill(name: "Editable", description: "A skill")

    get library_item_url(@library.slug, skill.path, mode: "edit")

    assert_response :success
    # The name is the heading you rename inline — there is no second name field
    # and no title beside it.
    assert_select "input[name=?]", "skill[name]"
    assert_select "textarea[name=?]", "skill[description]"
    assert_select "textarea#skill_body", {count: 0}
    assert_select "button", text: "Save"
  end

  # Conversion is a fact about the folder, so it is asked of the folder — in the
  # options menu on its page, where the download already is, and
  # without having to enter edit mode first.
  test "the options menu offers to turn the skill back into a folder" do
    skill = create_skill(name: "Convertible", description: "A skill")

    get library_item_url(@library.slug, skill.path)

    assert_select "a[href*=?]", "convert", text: "Convert to folder"
  end

  test "should update skill name" do
    skill = create_skill

    patch skill_url(skill), params: {
      skill: {
        name: "Updated Title"
      }
    }

    assert_redirected_to library_item_url(@library.slug, "updated-title")
    updated_skill = Skill.load(skill.id)
    assert_equal "updated-title", updated_skill.name
  end

  test "should update skill description" do
    skill = create_skill

    patch skill_url(skill), params: {
      skill: {
        description: "Updated description"
      }
    }

    assert_redirected_to skill_url(skill)
    updated_skill = Skill.load(skill.id)
    assert_equal "Updated description", updated_skill.description
    # Path should remain unchanged when only description changes
    assert_equal skill.path, updated_skill.path
  end

  test "should update skill body" do
    skill = create_skill(body: "Original body")

    patch skill_url(skill), params: {
      skill: {
        body: "Updated body content"
      }
    }

    assert_redirected_to skill_url(skill)
    updated_skill = Skill.load(skill.id)
    assert_includes updated_skill.body, "Updated body content"
  end

  test "should handle update with no changes" do
    skill = create_skill

    patch skill_url(skill), params: {
      skill: {}
    }

    assert_redirected_to skill_url(skill)
    # Skill should remain unchanged
    updated_skill = Skill.load(skill.id)
    assert_equal skill.name, updated_skill.name
  end

  # Destroy tests
  test "should archive skill" do
    skill1 = create_skill

    assert_difference(-> { Folder.skills.where(library: @library).count } => 0, -> { SkillIndex.active.where(folder_id: skill1.id).count } => -1) do
      delete skill_url(skill1)
    end

    assert_redirected_to library_root_url(@library.slug)
  end

  test "should destroy skill and return no content for json" do
    skill = create_skill

    delete skill_url(skill), as: :json
    assert_response :no_content
  end

  # Nothing is public: a signed-out visitor is sent to sign in, not shown a
  # narrowed listing.
  test "index sends a signed-out visitor to sign in" do
    reset!

    get skills_url
    assert_response :redirect
    assert_not_includes @response.body.to_s, "github-search"
  end

  # The listing draws the row the library's page draws: a skill is a folder, and a
  # skill's folder is blue.
  test "index rows lead with the blue skill folder" do
    get skills_url
    assert_response :success
    assert_select "svg[data-icon='folder'].text-info", minimum: 1
  end

  test "search lists only this library's skills, never another library's" do
    own = create_skill(name: "Deploy Helper")
    elsewhere = create_library!(name: "Elsewhere", owner: create_user!("stranger"))
    create_skill!(library: elsewhere, name: "deploy-checklist")

    get search_skills_url, params: {q: "Deploy"}
    assert_response :success

    ids = JSON.parse(response.body)["skills"].map { |s| s["id"] }
    assert_equal [own.id], ids
  end

  # The query goes into a LIKE pattern, so a wildcard a user types is searched
  # for rather than with: unescaped, "%" would match every skill they own, and
  # "_" any single character. It is a bind parameter, so this is not an
  # injection — it would be a search that quietly answers a different
  # question.
  test "a LIKE wildcard in the query is searched for, not interpreted" do
    get search_skills_url(q: "%")

    assert_response :success
    assert_empty JSON.parse(@response.body)["skills"],
      "a bare % must find skills literally named %, which is none"
  end

  test "an underscore matches a literal underscore, not any character" do
    get search_skills_url(q: "data_analysis")

    assert_response :success
    names = JSON.parse(@response.body)["skills"].map { it["name"] }
    refute_includes names, "data-analysis",
      "data_analysis must not match data-analysis by treating _ as a wildcard"
  end

  test "ordinary queries still match" do
    get search_skills_url(q: "data-analysis")

    assert_response :success
    assert_includes JSON.parse(@response.body)["skills"].map { it["name"] }, "data-analysis"
  end

  # ── Moving (ContentMoving) ────────────────────────────────────────────────

  test "move relocates the skill folder under the chosen parent" do
    skill = create_skill(name: "movable-skill")
    folder = @tasks

    patch library_item_url(@library.slug, skill.to_param, mode: "move"),
      params: {folder_id: folder.id}, as: :turbo_stream

    assert_response :success
    assert_includes response.body, "Skill moved"
    assert_equal folder.id, skill.folder.reload.parent_id
  end

  # ── Uploading a skill ─────────────────────────────────────────────────────
  #
  # The folder the skill lives in, or a ZIP of that folder. Both arrive as a
  # directory upload does: each file beside the path it had on disk.

  def upload_file(name, bytes, type = "text/markdown")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), type, original_filename: name)
  end

  def skill_md(name)
    "---\nname: #{name}\ndescription: Does a thing.\n---\nBody\n"
  end

  def zip_of(entries)
    require "zip"
    buffer = Zip::OutputStream.write_buffer do |zip|
      entries.each do |path, bytes|
        zip.put_next_entry(path)
        zip.write(bytes)
      end
    end
    Rack::Test::UploadedFile.new(StringIO.new(buffer.string), "application/zip",
      original_filename: "bundle.zip")
  end

  test "uploading the folder a skill lives in lands on the skill" do
    post upload_skills_url, params: {
      last_batch: "1",
      files: {
        "0" => {path: "Web Perf/SKILL.md", file: upload_file("SKILL.md", skill_md("web-perf"))},
        "1" => {path: "Web Perf/references/notes.md", file: upload_file("notes.md", "# Notes")}
      }
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    skill = Folder.skills.find_by!(library: @library, name: "web-perf")
    assert_equal library_item_path(@library.slug, "web-perf"), JSON.parse(response.body)["url"]
    assert skill.content_items.exists?(name: "SKILL.md")
    assert skill.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  # A ZIP is the same folder in one part, so it unpacks to the same skill.
  test "uploading a ZIP of that folder lands on the same skill" do
    post upload_skills_url, params: {
      last_batch: "1",
      files: {"0" => {path: "web-perf.zip", file: zip_of(
        "web-perf/SKILL.md" => skill_md("web-perf"),
        "web-perf/references/notes.md" => "# Notes"
      )}}
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    skill = Folder.skills.find_by!(library: @library, name: "web-perf")
    assert_equal library_item_path(@library.slug, "web-perf"), JSON.parse(response.body)["url"]
    assert skill.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  # The archive names the skill when nothing else can: its files sat at the top
  # of it, so there is no folder to read a name from.
  test "a ZIP holding the skill's files at the top is named after the archive" do
    post upload_skills_url, params: {
      last_batch: "1",
      files: {"0" => {path: "Deep Research.zip", file: zip_of("SKILL.md" => skill_md("deep-research"))}}
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    assert Folder.skills.exists?(library: @library, name: "deep-research")
  end

  # Not a refusal: the files are the person's either way. They land as a folder,
  # and the flash says what is missing.
  test "a folder with no SKILL.md lands as a folder and says why" do
    post upload_skills_url, params: {
      last_batch: "1",
      files: {"0" => {path: "notes/a.md", file: upload_file("a.md", "# A")}}
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    folder = Folder.active.find_by!(library: @library, name: "notes")
    assert_not folder.skill?
    assert folder.content_items.exists?(name: "a.md")
    assert_match "SKILL.md", flash[:notice]
  end

  # Fifty files per request, so a second batch has to find the folder the first
  # one made rather than leave a "-2" beside it.
  test "a second batch adds to the skill the first batch made" do
    post upload_skills_url, params: {
      files: {"0" => {path: "web-perf/SKILL.md", file: upload_file("SKILL.md", skill_md("web-perf"))}}
    }, headers: {"Accept" => "application/json"}
    assert_response :success

    post upload_skills_url, params: {
      last_batch: "1",
      files: {"0" => {path: "web-perf/references/notes.md", file: upload_file("notes.md", "# Notes")}}
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    assert_equal 1, Folder.skills.where(library: @library, name: "web-perf").count
    assert_not Folder.active.exists?(library: @library, name: "web-perf-2")
    skill = Folder.skills.find_by!(library: @library, name: "web-perf")
    assert skill.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  test "uploading nothing is refused with a message rather than a blank folder" do
    post upload_skills_url, params: {last_batch: "1"},
      headers: {"Accept" => "application/json"}

    assert_response :unprocessable_content
    assert_match(/skill folder/, JSON.parse(response.body)["error"])
  end
end

# The skill's ledger on its page, and whole-skill rollback from it.
class SkillsControllerVersionsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("ledger-keeper")
    @library = create_library!(name: "Ledger", owner: @user)
    sign_in @user
    @skill = SkillManager.create!(library: @library, name: "Ledger", description: "d", body: "v1", user: @user)
    @folder = @skill.folder
    SkillVersioner.record!(@folder, source: "editor", user: @user)
    SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)
    SkillVersioner.record!(@folder, source: "editor", user: @user)
  end

  def skill_url(mode: nil, **params)
    library_item_url(@library.slug, @skill.to_param, **{mode: mode}.compact, **params)
  end

  test "the page lists the skill's versions newest first with a roll back for the older ones" do
    get skill_url
    assert_response :success
    history = library_item_path(@library.slug, @skill.to_param, mode: "history")
    assert_select "turbo-frame[loading=lazy][src='#{history}']"

    get history
    assert_response :success
    assert_match(/v2.*v1/m, response.body)
    assert_select "form[action='#{library_item_path(@library.slug, @skill.to_param, mode: "rollback_version", version_number: 1)}']"
    assert_select "form[action='#{library_item_path(@library.slug, @skill.to_param, mode: "rollback_version", version_number: 2)}']", count: 0
  end

  test "rollback_version restores the tree as a new version" do
    post skill_url(mode: "rollback_version", version_number: 1)

    assert_redirected_to library_item_path(@library.slug, @skill.to_param)
    assert_equal 3, @folder.reload.current_skill_version.version_number
    assert_equal "rollback", @folder.current_skill_version.source
    assert_includes Skill.load(@folder.id).tree["SKILL.md"], "v1"
  end

  test "rollback_version of an unknown version is refused" do
    post skill_url(mode: "rollback_version", version_number: 42)
    assert_response :redirect
    assert_match(/No version 42/, flash[:alert])
    assert_equal 2, @folder.reload.current_skill_version.version_number
  end

  test "rollback_version is refused under a mirror" do
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/ledger", default_branch: "main")
    post skill_url(mode: "rollback_version", version_number: 1)
    assert_response :redirect
    assert_match(/synced from a repository/, flash[:alert])
  end

  # The skill IS the mirror here. Its row is the person's, so the page offers
  # Edit — but a rollback rewrites its files, which are the repository's, and the
  # service refuses one (the test above). The button must not be there either.
  test "a skill that is the mirror shows no roll back" do
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/ledger", default_branch: "main")
    get skill_url
    assert_response :success
    assert_select "form[action*='rollback_version']", count: 0
  end
end
