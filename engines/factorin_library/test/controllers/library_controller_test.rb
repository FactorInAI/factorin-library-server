# frozen_string_literal: true

require "test_helper"

# The library, addressed: /:library_slug is its root and /:library_slug/*path is
# one node in it.
#
# What the node cases pin is that the kind is not part of the address — a note,
# a prompt, an attachment, a skill and a file inside a skill are all reached the
# same way — and the parity that follows from it: two siblings sit at URLs that
# differ only in their last segment, so a relative href in a rendered body lands
# on its sibling with nobody rewriting the href.
#
# What the root cases pin is the other half of the same rule: a kind filters the
# root and is never a segment of it, so nothing is claimed at the top of a
# library that a folder might want to be called.
class LibraryControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("addresser")
    @library = create_library!(name: "Addresses", owner: @admin)
    open = create_folder!(library: @library, parent: create_folder!(library: @library, name: "tasks"), name: "open")
    @note = create_note!(library: @library, folder: open, name: "Test Task One.md", body: "A task")
    @prompt = create_prompt!(library: @library, name: "Test Prompt One.md", body: "Do it.")
    @skill = create_skill!(library: @library, name: "data-analysis")
    SkillFileManager.add_file!(skill_id: @skill.id, directory: "scripts/", filename: "analyze.py",
      body: "print('analyze')", user: @admin)
    SkillFileManager.add_file!(skill_id: @skill.id, directory: "scripts/", filename: "visualize.py",
      body: "print('visualize')", user: @admin)
    @folder = open
    sign_in @admin
  end

  def library_url(path, **) = library_item_url(@library.slug, path: path, **)

  def skill_file(path) = SkillFileManager.find_file(skill_id: @skill.id, path: path)

  # The kind is not in the URL, so nothing about the address distinguishes
  # these two — which is exactly why converting one into the other cannot
  # move its page.
  test "note and prompt paths differ only by their own names" do
    # Escaping is the URL's business; unescaped, the path is the library slug
    # followed by the node's own library path and nothing else.
    address = ->(item) { URI::DEFAULT_PARSER.unescape(URI.parse(library_url(item.path)).path) }

    assert_equal "/#{@library.slug}/#{@note.path}", address.call(@note)
    assert_equal "/#{@library.slug}/#{@prompt.path}", address.call(@prompt)
  end

  # Siblings in one folder differ in one segment, which is the whole property a
  # browser needs to resolve `[b](b.md)` next to `a.md` on its own.
  test "siblings differ only in the last segment" do
    a = skill_file("scripts/analyze.py")
    b = skill_file("scripts/visualize.py")

    dir = ->(item) { URI.parse(library_url(item.path)).path.rpartition("/").first }
    assert_equal dir.call(a), dir.call(b)
  end

  # A skill's SKILL.md is the skill's own page, the same alias the resolver
  # applies to a link.
  test "a skill's SKILL.md resolves to the skill" do
    get library_url("#{@skill.path}/#{SkillMd::FILENAME}")
    assert_response :success
  end

  # The verb is a query parameter, never a path segment — so a file may be
  # named "edit" without the router having to guess.
  test "mode=edit opens the editor for the item at the path" do
    get library_url(@note.path, mode: "edit")
    assert_response :success
  end

  test "mode=download hands over the file" do
    get library_url(@note.path, mode: "download")
    assert_response :success
    assert_match(/attachment/, response.headers["Content-Disposition"].to_s)
  end

  test "an unknown mode is not found" do
    get library_url(@note.path, mode: "destroy")
    assert_response :not_found
  end

  test "a path that names nothing is not found" do
    get library_url("nowhere/at all.md")
    assert_response :not_found
  end

  # Asked for by the page's frame (a link followed from a note), the answer
  # fills the frame, so the pane says so rather than showing missing content.
  test "a path that names nothing, asked for by the page's frame, says so in the frame" do
    get library_url("nowhere/at all.md"), headers: {"Turbo-Frame" => "main_content"}

    assert_response :not_found
    assert_select "turbo-frame#main_content", text: /Nothing here/
  end

  # A folder has a page, at its own library path like everything else. It is
  # where what a folder decides for the things inside it is decided.
  test "an ordinary folder has a page at its own path" do
    get library_url(@folder.path)

    assert_response :success
    assert_select "form#folder_form"
  end

  # Resolution is strict: a bare name that happens to be unique elsewhere in the
  # library is not the thing at this address.
  test "a bare leaf name does not fall back to a search" do
    get library_url(@note.name)
    assert_response :not_found
  end

  test "another library's content is not reachable through this library's slug" do
    stranger = create_user!("stranger")
    elsewhere = create_library!(name: "Elsewhere", owner: stranger)
    skill = create_skill!(library: elsewhere, name: "other-skill")

    get library_url("#{skill.path}/#{SkillMd::FILENAME}")
    assert_response :not_found
  end

  # ── The root ─────────────────────────────────────────────────────────────

  # The listing is a view over the library, so a kind nobody holds is not a
  # page — and neither is a word that only looks like one.
  test "a kind the library has no listing for is not found" do
    get library_root_url(@library.slug, kind: "skill_file")
    assert_response :not_found

    get library_root_url(@library.slug, kind: "nonsense")
    assert_response :not_found
  end

  test "the form that makes something asks which kind" do
    get library_root_url(@library.slug, mode: "new", kind: "note")
    assert_response :success

    get library_root_url(@library.slug, mode: "new", kind: "nonsense")
    assert_response :not_found
  end

  # A library path is an address, not a page, so a slug naming no library this
  # viewer can reach is missing whatever the verb asked for, and a non-member
  # is not told apart from a stranger.
  test "a library nobody can reach is missing, whatever the verb" do
    get "/nosuchlibrary/some/note.md"
    assert_response :not_found

    [:patch, :put, :post, :delete].each do |verb|
      send(verb, "/nosuchlibrary/some/note.md")
      assert_response :not_found, "#{verb.upcase} on an unknown library"
    end
  end

  test "writing into a library the viewer is not a member of is missing too" do
    elsewhere = create_library!(name: "Not mine", owner: create_user!("owner"))

    patch "/#{elsewhere.slug}/some/note.md"
    assert_response :not_found
  end

  # The root and the node share a controller but not an action name, which is
  # what lets url_for tell the two routes apart when it rebuilds the page's own
  # URL — the canonical link in <head> is generated that way.
  test "the root and a node in it generate their own URLs, not each other's" do
    assert_equal "/#{@library.slug}", library_root_path(@library.slug)
    assert_equal "/#{@library.slug}/#{ERB::Util.url_encode(@note.path).gsub("%2F", "/")}",
      library_item_path(@library.slug, @note.path)
  end

  # A scanner posting to /wp/xmlrpc.php has no session and so no token. It is
  # sent to sign in, as any anonymous request is, rather than failing the
  # forgery check and being reported as an error.
  test "an anonymous POST to a path that is not a library is sent to sign in" do
    reset!

    with_forgery_protection do
      post "/wp-site/xmlrpc.php", params: "<methodCall/>", headers: {"CONTENT_TYPE" => "text/xml"}
      assert_equal sign_in_page_path, URI(response.location).path

      post "/v1/graphql", params: {query: "{ __typename }"}
      assert_equal sign_in_page_path, URI(response.location).path
    end
  end

  test "a signed-in POST without a token is still refused as a forgery" do
    with_forgery_protection do
      patch library_url(@note.path), params: {note: {body: "x"}}
    end

    assert_response :unprocessable_content
  end

  private

  def with_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    yield
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  # ── Following a link the browser guessed at (#follow_link) ──────────────

  test "a link whose standard reading finds nothing is read with the resolver's fallbacks and followed" do
    # From tasks/open/Test Task One.md, "data-analysis/SKILL.md" is not under
    # tasks/open, so it is read from the library root.
    get library_url("tasks/open/data-analysis/SKILL.md", from: "tasks/open/Test Task One.md", link: "data-analysis/SKILL.md")
    assert_redirected_to "/#{@library.slug}/data-analysis"

    # And a bare name found elsewhere by its unique name.
    get library_url("tasks/open/Test Prompt One.md", from: "tasks/open/Test Task One.md", link: "Test Prompt One.md")
    assert_redirected_to "/#{@library.slug}/Test%20Prompt%20One.md"
  end

  test "an image's bytes are followed to the file's download" do
    get library_url("tasks/open/Test Prompt One.md", mode: "download", from: "tasks/open/Test Task One.md", link: "Test Prompt One.md")
    assert_redirected_to "/#{@library.slug}/Test%20Prompt%20One.md?mode=download"
  end

  test "a link is followed only from a file the reader can read, to one they can read" do
    reader = create_user!("granted")
    grant!(reader, @folder)
    sign_in reader

    get library_url("tasks/open/Test Prompt One.md", from: "tasks/open/Test Task One.md", link: "Test Prompt One.md")
    assert_response :not_found

    get library_url("Elsewhere/Test Task One.md", from: "Test Prompt One.md", link: "Test Task One.md")
    assert_response :not_found
  end

  test "a missing path with no link to follow is still a 404" do
    get library_url("tasks/open/Nothing.md", from: "tasks/open/Test Task One.md", link: "Nothing.md")
    assert_response :not_found
  end
end
