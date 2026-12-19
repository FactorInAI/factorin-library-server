# frozen_string_literal: true

require "test_helper"

class FoldersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("folder-keeper")
    @library = create_library!(name: "Folders", owner: @user)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    sign_in @user
  end

  # ── The folder's own page ─────────────────────────────────────────────────
  #
  # A folder decides the license for everything inside it. That needs a page,
  # and its address is the folder's own library path.

  def folder_page_url(folder = @tasks)
    library_item_url(@library.slug, folder.path)
  end

  # The same two states a content item's page has: read, then edit on purpose.
  test "a folder has a page at its own library path, read-only until you say so" do
    get folder_page_url

    assert_response :success
    assert_select "form#folder_form"
    assert_select "a[href*=?]", "mode=edit"
    assert_select "button", {text: "Save", count: 0}
  end

  test "the edit state carries the fields and the same Save it always had" do
    get folder_page_url(@tasks) + "?mode=edit"

    assert_response :success
    assert_select "input[name=?]", "folder[name]"
    # A folder is moved by picking its parent, not only by dragging it.
    assert_select "input[type=hidden][name=?]", "folder[folder_id]"
    assert_select "button", text: "Save"
    assert_select "a", text: "Cancel"
  end

  test "the picker cannot offer the folder itself as its own destination" do
    child = FolderManager.create!(library: @library, name: "child", parent: @tasks)

    get folder_page_url(child) + "?mode=edit"

    assert_response :success
    assert_select "li[role=option][data-id=?]", child.id.to_s, {count: 0}
  end

  test "the page moves the folder to the parent that was picked" do
    destination = FolderManager.create!(library: @library, name: "elsewhere")

    patch folder_page_url, params: {folder: {name: @tasks.name, folder_id: destination.id}}

    assert_equal destination.id, @tasks.reload.parent_id
    assert_equal "elsewhere/tasks", @tasks.path
  end

  test "the page saves what the folder says about everything inside it" do
    patch folder_page_url, params: {folder: {name: @tasks.name, license: "MIT"}}

    @tasks.reload
    assert_equal "MIT", @tasks.license
  end

  test "a blank license clears it back to inheriting" do
    @tasks.update!(license: "MIT")

    patch folder_page_url, params: {folder: {name: @tasks.name, license: "None"}}

    assert_nil @tasks.reload.license
  end

  test "renaming from the page moves the folder and lands on its new path" do
    patch folder_page_url, params: {folder: {name: "Renamed"}}

    assert_equal "Renamed", @tasks.reload.name
    assert_navigates_to library_item_path(@library.slug, @tasks.path)
  end

  # Turning a folder into a skill is asked of the folder, in its options menu,
  # and without entering edit mode. A folder that cannot become one simply is
  # not offered it — the reason is not worth a paragraph.
  test "a plain folder's page carries the options menu, with no visibility switch" do
    get folder_page_url

    assert_response :success
    assert_select "[data-content-item-options-url-value=?]",
      library_item_path(@library.slug, @tasks.path) do
      assert_select "[role=option]", count: 0
    end
  end

  test "a folder that cannot become a skill is not offered it, and is told nothing" do
    get folder_page_url

    assert_response :success
    assert_select "a", {text: "Convert to skill", count: 0}
    assert_select "p", {text: /needs a SKILL\.md/, count: 0}
  end

  test "a folder holding a manifest is offered the conversion" do
    NoteManager.create!(library: @library, name: "SKILL.md", user: @user,
      body: "---\nname: tasks\ndescription: d\n---\n", folder: @tasks)

    get folder_page_url

    assert_select "a[href*=?]", "convert", text: "Convert to skill"
  end

  # A folder inside a skill is the skill's structure. The skill decides the
  # license for everything under it, so its subfolders have no page of their
  # own to decide it on.
  test "a folder inside a skill has no page" do
    skill = SkillManager.create!(library: @library, name: "Paged",
      description: "Has subfolders", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/",
      filename: "note.md", body: "x", user: @user)

    get library_item_url(@library.slug, "#{skill.path}/references")

    assert_response :not_found
  end

  # Two cards and a drop zone that takes a directory as well as files: the
  # zone has a file picker and a directory picker, since one input cannot be
  # both.
  test "new offers a blank folder, a mirror, and a zone that takes a directory" do
    get library_new_folder_url(@library.slug)

    assert_response :success
    assert_select "a[href=?]", library_new_folder_path(@library.slug, form: "create")
    assert_select "a[href=?]", library_new_folder_path(@library.slug, form: "mirror")
    assert_select "input[type=file]", count: 2
    assert_select "input[type=file][webkitdirectory]", count: 1
  end

  test "new carries the folder the menu was opened on through to both forms" do
    get library_new_folder_url(@library.slug, folder_id: @tasks.id)

    assert_response :success
    assert_select "a[href=?]", library_new_folder_path(@library.slug, form: "create", folder_id: @tasks.id)
    assert_select "a[href=?]", library_new_folder_path(@library.slug, form: "mirror", folder_id: @tasks.id)
  end

  # It is the page a folder has, in the state it is in before it exists — one
  # form for making one and for everything about one that already does.
  test "the blank folder form is the folder page, preselecting where it lands" do
    get library_new_folder_url(@library.slug, form: "create", folder_id: @tasks.id)

    assert_response :success
    assert_select "form[action=?][method=post]", library_folders_path(@library.slug)
    assert_select "input[type=hidden][name=?][value=?]", "folder[folder_id]", @tasks.id.to_s
    assert_select "li[role=option][data-id=?][aria-selected=true]", @tasks.id.to_s
    assert_select "button[type=submit]", text: "Create"
    # Nothing that acts on a thing that is not there yet.
    assert_select ".hidden.sm\\:block a", count: 0
  end

  test "creates a folder at the library root and lands on it" do
    assert_difference "Folder.count", 1 do
      post library_folders_url(@library.slug), params: {folder: {name: "Reading"}}
    end

    folder = Folder.find_by(library: @library, name: "Reading")
    assert_nil folder.parent_id
    assert_redirected_to LibraryPathBuilder.page_path(folder.path, library: @library.slug)
  end

  # The form sits in main_content, so a Turbo submission is sent the whole
  # page: a redirect followed inside the frame would leave the address bar on
  # the form.
  test "creating a folder from the frame navigates the whole page to it" do
    post library_folders_url(@library.slug), params: {folder: {name: "Framed"}}, as: :turbo_stream

    folder = Folder.find_by!(library: @library, name: "Framed")
    assert_response :success
    assert_includes response.body, 'action="navigate_frame"'
    assert_includes response.body, 'target="_top"'
    assert_includes response.body, LibraryPathBuilder.page_path(folder.path, library: @library.slug)
  end

  test "a colliding name re-renders the form instead of creating" do
    assert_no_difference "Folder.count" do
      post library_folders_url(@library.slug), params: {folder: {name: "open", folder_id: @tasks.id}}
    end

    assert_response :unprocessable_content
  end

  # Renaming is done on the folder's own page, beside everything else a folder
  # decides — there is no second form for it.
  test "renames a folder from its page, and its descendants follow" do
    patch library_item_url(@library.slug, @tasks.path), params: {folder: {name: "chores"}}

    assert_response :redirect
    assert_equal "chores", @tasks.reload.name
    assert_equal "chores/open", @open.reload.path
  end

  test "a rename the folder refuses says so on the page it was asked on" do
    Folder.create!(library: @library, name: "taken")

    patch library_item_url(@library.slug, @tasks.path), params: {folder: {name: "taken"}}

    assert_response :redirect
    assert_match(/taken/, flash[:alert])
    assert_equal "tasks", @tasks.reload.name
  end

  test "converts a qualifying folder to a skill and back" do
    folder = FolderManager.create!(library: @library, name: "my-skill")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\nname: my-skill\ndescription: Does a thing\n---\n\nBody")

    patch library_convert_folder_url(@library.slug, id: folder.id), params: {kind: "skill"}
    assert folder.reload.skill?

    patch library_convert_folder_url(@library.slug, id: folder.id), params: {kind: "folder"}
    assert_redirected_to library_root_path(@library.slug)
    refute folder.reload.skill?
  end

  test "a folder that does not qualify as a skill reports why" do
    folder = FolderManager.create!(library: @library, name: "my-skill")

    patch library_convert_folder_url(@library.slug, id: folder.id), params: {kind: "skill"}

    assert_redirected_to library_root_path(@library.slug)
    assert_match "SKILL.md", flash[:alert]
    assert_nil folder.reload.kind
  end

  test "another library's folder is not reachable" do
    elsewhere = create_library!(name: "Elsewhere", owner: create_user!("stranger"))
    foreign = create_folder!(library: elsewhere, name: "theirs")

    delete library_folder_url(@library.slug, id: foreign.id)

    assert_redirected_to library_root_path(@library.slug)
    assert_not foreign.reload.is_archived
  end

  # ── Uploading a directory ─────────────────────────────────────────────────
  #
  # Paths travel beside their files, because Rack keeps only a filename's
  # basename; the client batches them and asks for JSON each time.

  def upload_file(name, bytes, type = "text/markdown")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), type, original_filename: name)
  end

  test "upload keeps the directory's shape under the chosen folder and says where to go" do
    post library_upload_folder_url(@library.slug), params: {
      folder_id: @tasks.id, last_batch: "1",
      files: {
        "0" => {path: "refs/a.md", file: upload_file("a.md", "# A")},
        "1" => {path: "web-perf/SKILL.md", file: upload_file("SKILL.md", "---\nname: web-perf\ndescription: Speed.\n---\nBody\n")}
      }
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal 2, body["created"]
    assert_includes body["url"], @tasks.path

    refs = @tasks.children.find_by!(name: "refs")
    assert refs.content_items.exists?(name: "a.md")
    assert @tasks.children.find_by!(name: "web-perf").skill?
  end

  test "a directory uploaded whole lands on the folder it became" do
    post library_upload_folder_url(@library.slug), params: {
      folder_id: @tasks.id, last_batch: "1",
      files: {
        "0" => {path: "reading/a.md", file: upload_file("a.md", "# A")},
        "1" => {path: "reading/deep/b.md", file: upload_file("b.md", "# B")}
      }
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    reading = @tasks.children.find_by!(name: "reading")
    assert_equal LibraryPathBuilder.page_path(reading.path, library: @library.slug), response.parsed_body["url"]
  end

  # The client takes the last batch's URL, so a batch that changed nothing has
  # to answer as the ones before it did.
  test "a directory uploaded again unchanged still lands on its folder" do
    2.times do
      post library_upload_folder_url(@library.slug), params: {
        folder_id: @tasks.id, last_batch: "1",
        files: {"0" => {path: "reading/a.md", file: upload_file("a.md", "# A")}}
      }, headers: {"Accept" => "application/json"}
    end

    assert_equal 0, response.parsed_body["created"]
    reading = @tasks.children.find_by!(name: "reading")
    assert_equal LibraryPathBuilder.page_path(reading.path, library: @library.slug), response.parsed_body["url"]
  end

  # Discovery renames the folder it makes a skill, so the answer is the folder
  # by what it is now called.
  test "a skill uploaded under a name discovery changes lands on the renamed skill" do
    post library_upload_folder_url(@library.slug), params: {
      folder_id: @tasks.id, last_batch: "1",
      files: {"0" => {path: "Web Perf/SKILL.md", file: upload_file("SKILL.md", "---\nname: web-perf\ndescription: Speed.\n---\nBody\n")}}
    }, headers: {"Accept" => "application/json"}

    skill = @tasks.children.find_by!(name: "web-perf")
    assert skill.skill?
    assert_equal LibraryPathBuilder.page_path(skill.path, library: @library.slug), response.parsed_body["url"]
  end

  # A folder inside a skill has no page, so an upload into one lands on the
  # skill; for a member granted that folder alone, on the root.
  test "an upload into a skill's folder lands on the skill, or the root when the skill is not readable" do
    skill = create_skill!(library: @library, name: "triage", user: @user)
    refs = create_folder!(library: @library, parent: skill, name: "refs")
    params = {folder_id: refs.id, last_batch: "1", files: {"0" => {path: "a.md", file: upload_file("a.md", "# A")}}}

    post library_upload_folder_url(@library.slug), params: params, headers: {"Accept" => "application/json"}
    assert_equal LibraryPathBuilder.page_path(skill.path, library: @library.slug), response.parsed_body["url"]

    guest = create_user!("refs-only")
    grant!(guest, refs, role: "editor")
    sign_in guest
    params[:files]["0"] = {path: "b.md", file: upload_file("b.md", "# B")}
    post library_upload_folder_url(@library.slug), params: params, headers: {"Accept" => "application/json"}
    assert_equal 1, response.parsed_body["created"]
    assert_equal library_root_path(@library.slug), response.parsed_body["url"]
  end

  test "upload refuses a path that steps outside the folder as a row error and lands the rest" do
    post library_upload_folder_url(@library.slug), params: {
      folder_id: @tasks.id,
      files: {"0" => {path: "../x.md", file: upload_file("x.md", "x")}, "1" => {path: "ok.md", file: upload_file("ok.md", "y")}}
    }, headers: {"Accept" => "application/json"}

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal 1, body["created"]
    assert body["errors"].key?("../x.md")
  end

  test "upload with nothing in it is refused" do
    post library_upload_folder_url(@library.slug), params: {folder_id: @tasks.id},
      headers: {"Accept" => "application/json"}

    assert_response :unprocessable_content
  end

  test "the new-folder interstitial offers a directory picker beside the file picker" do
    get library_new_folder_url(@library.slug, folder_id: @tasks.id)

    assert_response :success
    assert_select "input[type=file][webkitdirectory]"
    assert_select "form[data-upload-progress-directory-value=true]"
  end
end

# The git section of the folder page: a folder becomes a mirror by attaching
# a GitHub source, and a mirror is brought to its ref by a queued sync.
class FoldersControllerMirrorTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("mirrorer")
    @library = create_library!(name: "Mirrors", owner: @user)
    @folder = create_folder!(library: @library, name: "vendor")
    sign_in @user
  end

  def page_url(folder = @folder) = library_item_url(@library.slug, folder.path)

  def make_mirror(folder = @folder)
    folder.create_git_source!(source: "github", source_url: "https://github.com/cloudflare/skills",
      default_branch: "main")
    folder
  end

  # A source is written when the folder is made and never after: the page has
  # no field for one, and the update path does not read the key even when
  # something posts it anyway.
  test "the page offers a plain folder no git source at all" do
    get page_url, params: {mode: "edit"}
    assert_response :success
    assert_select "input[name='folder[git_source_attributes][source]']", count: 0
    assert_select "input[name='folder[git_source_attributes][source_url]']", count: 0
  end

  test "a folder cannot be made a mirror after the fact" do
    assert_no_enqueued_jobs(only: SyncFolderJob) do
      patch page_url, params: {folder: {name: "vendor", git_source_attributes: {
        source: "github", source_url: "https://github.com/cloudflare/skills", default_branch: "v1"
      }}}
    end

    assert_not @folder.reload.mirror?
    assert_nil @folder.git_source
  end

  test "a mirror's source cannot be repointed after the fact" do
    make_mirror

    patch page_url, params: {folder: {name: "vendor", git_source_attributes: {
      id: @folder.git_source.id, source_url: "https://github.com/other/repo", default_branch: "v2"
    }}}

    @folder.reload
    assert_equal "https://github.com/cloudflare/skills", @folder.git_source.source_url
    assert_equal "main", @folder.git_source.ref
  end

  # The mirror's own row is the person's: its page offers Edit, and a rename
  # goes through; a folder inside it offers Sync and no Edit.
  test "a mirror's own page offers Edit and takes a rename; a folder inside does not" do
    mirror = make_mirror
    inside = Folder.create!(library: @library, parent: mirror, name: "docs")

    get library_item_path(@library.slug, mirror.path)
    assert_select "a.btn", text: "Edit"
    get library_item_path(@library.slug, inside.path)
    assert_select "a.btn", text: "Edit", count: 0

    patch library_item_path(@library.slug, mirror.path), params: {folder: {name: "vendor"}}
    assert_equal "vendor", mirror.reload.name
    assert_equal "vendor/docs", inside.reload.path
  end

  # ?mode=edit asks the access level rather than forcing @viewer_editable, so
  # it never hands out the fully editable page whose own show action refuses
  # to offer Edit.
  test "a folder inside a mirror gets no editable form even at its edit URL" do
    mirror = make_mirror
    inside = Folder.create!(library: @library, parent: mirror, name: "docs")

    get library_item_path(@library.slug, inside.path, mode: "edit")

    assert_response :success
    assert_select "input[name=?]", "folder[license]", 0
    assert_select "button", text: "Save", count: 0
  end

  test "a mirror's own edit page still offers its license" do
    mirror = make_mirror

    get library_item_path(@library.slug, mirror.path, mode: "edit")

    assert_response :success
    assert_select "input[name=?]", "folder[license]", 1
  end

  test "a mirror's page shows where it comes from and offers a sync" do
    make_mirror.git_source.record_sync!("d" * 40)

    get page_url
    assert_response :success
    assert_select "a[href='https://github.com/cloudflare/skills/tree/main']"
    assert_match(/at ddddddd/, response.body)
    # A prefix match: the button carries ?force=1 so a manual sync reconciles
    # rather than short-circuiting on the SHA (Folders::PageComponent#sync_path).
    assert_select "a[href^='#{library_git_sync_folder_path(@library.slug, @folder)}']"
  end

  # ── Making one ───────────────────────────────────────────────────────────
  #
  # A repository comes with the folder or not at all, so "Mirror from GitHub"
  # is the folder form with a source on it, posting where every other new
  # folder posts.

  test "the interstitial's mirror card opens the folder form with a git section" do
    get library_new_folder_url(@library.slug, form: "mirror")

    assert_response :success
    assert_select "form[action=?]", library_folders_path(@library.slug)
    assert_select "input[name='folder[git_source_attributes][source_url]']"
    assert_select "input[name='folder[git_source_attributes][source]'][value=github]"
    assert_select "input[name='folder[git_source_attributes][default_branch]']"
    assert_select "input[name='folder[git_source_attributes][source_path]']"
    assert_select "li[role=option][data-id=local]", count: 0
    # Nightly sync is the same switch the mirror's page shows, wired as a field
    # because there is nothing to PATCH until this form is saved.
    assert_select "input[type=checkbox][role=switch][name='folder[git_source_attributes][auto_sync]']"
  end

  test "creating a folder with a source makes a mirror and syncs it there and then" do
    synced = []
    FolderGitSyncer.stub(:sync!, ->(folder) {
      synced << folder.id
      folder
    }) do
      post library_folders_url(@library.slug), params: {folder: {
        name: "cloudflare-skills",
        git_source_attributes: {
          source_url: "https://github.com/cloudflare/skills", default_branch: "v1",
          source_path: "skills", auto_sync: "1"
        }
      }}
    end

    mirror = Folder.find_by!(library: @library, name: "cloudflare-skills")
    assert_equal [mirror.id], synced
    assert mirror.mirror?
    assert_equal "v1", mirror.git_source.ref
    assert_equal "skills", mirror.git_source.source_path
    assert mirror.git_source.auto_sync?
    assert_redirected_to library_item_path(@library.slug, mirror.path)
  end

  test "a folder form with no repository named is still just a folder" do
    post library_folders_url(@library.slug), params: {folder: {
      name: "plain", git_source_attributes: {source_url: "", default_branch: "main"}
    }}

    folder = Folder.find_by!(library: @library, name: "plain")
    assert_not folder.mirror?
    assert_nil folder.git_source
  end

  # A mirror's settings are changed the way the new mirror's form sets them:
  # shown as they are on its page, and fields of its Edit form, saved with it.
  test "a mirror's page shows Sync nightly as it is, and changes nothing from there" do
    make_mirror

    get page_url
    assert_select "[data-mirror-settings] span[role=switch][aria-disabled=true][aria-checked=false]"
    assert_select "[data-mirror-settings] a[role=switch]", count: 0
  end

  test "in Edit mode Sync nightly is a field of the folder's form, saved with it" do
    make_mirror

    get "#{page_url}?mode=edit"
    assert_select "form#folder_form input[type=checkbox][role=switch][name='folder[git_source_attributes][auto_sync]']"

    patch page_url, params: {folder: {name: @folder.name, git_source_attributes: {auto_sync: "1"}}}
    assert_response :redirect
    assert @folder.reload.git_source.auto_sync?

    patch page_url, params: {folder: {name: @folder.name, git_source_attributes: {auto_sync: "0"}}}
    assert_not @folder.reload.git_source.auto_sync?
  end

  # A grant reaches the mirror's content, not how its repository is read.
  test "a grant that may rename a mirror changes none of its settings, and the page offers none" do
    shared = create_folder!(library: @library, name: "shared")
    @folder.update!(parent: shared)
    make_mirror
    granted = create_user!("granted")
    grant!(granted, shared, role: "editor")
    sign_in granted

    get "#{page_url}?mode=edit"
    assert_response :success
    assert_select "input[name='folder[git_source_attributes][auto_sync]']", count: 0
    assert_select "[data-mirror-settings] span[role=switch][aria-disabled=true]"

    patch page_url, params: {folder: {name: "renamed", git_source_attributes: {auto_sync: "1"}}}
    assert_redirected_to(/mode=edit/)
    assert_not @folder.reload.git_source.auto_sync?
    assert_equal "vendor", @folder.name, "a refused save writes nothing"

    patch page_url, params: {folder: {name: "renamed", git_source_attributes: {auto_sync: "0"}}}
    assert_equal "renamed", @folder.reload.name, "settings posted as they are leave the rest to save"
  end

  test "a folder that is no mirror saves no mirror's setting, and gains no source" do
    patch page_url, params: {folder: {name: @folder.name, git_source_attributes: {auto_sync: "1"}}}

    assert_response :redirect
    assert_nil @folder.reload.git_source
  end

  test "git_sync queues a sync of the mirror the folder belongs to" do
    make_mirror
    inside = Folder.create!(library: @library, parent: @folder, name: "docs")

    assert_enqueued_with(job: SyncFolderJob, args: [@folder.id, {force: false}]) do
      patch library_git_sync_folder_url(@library.slug, inside)
    end
    assert_response :redirect
  end

  test "git_sync of a folder outside any mirror is refused" do
    assert_no_enqueued_jobs(only: SyncFolderJob) do
      patch library_git_sync_folder_url(@library.slug, @folder)
    end
    assert_response :redirect
    assert_match(/not synced/, flash[:alert])
  end

  test "a folder inside a mirror says which mirror, and cannot get a source of its own" do
    make_mirror
    inside = Folder.create!(library: @library, parent: @folder, name: "docs")

    get page_url(inside)
    assert_response :success
    assert_match(/Part of/, response.body)
    assert_select "a", text: "vendor"

    get page_url(inside), params: {mode: "edit"}
    assert_select "input[name='folder[git_source_attributes][source_url]']", count: 0
  end
end
