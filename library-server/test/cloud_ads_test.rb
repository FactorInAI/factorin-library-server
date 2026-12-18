require "test_helper"

# The one place this server mentions the hosted edition (CloudAds), and where
# it does: any upload that stores a Word document or a PDF as a file, after
# which a toast says the hosted edition would have made a note of it; the note
# form, under its drop zone; and above a mirror's, a prompt's and a skill's
# name, each drawn by CloudAdComponent.
class CloudAdsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("uploader")
    @library = create_library!(name: "Uploads", owner: @user)
    sign_in @user
  end

  def file(name, bytes = "%PDF-1.4 fake", content_type = "application/octet-stream")
    Rack::Test::UploadedFile.new(StringIO.new(bytes), content_type, original_filename: name)
  end

  def upload_url(kind) = library_root_url(@library.slug, mode: "upload", kind: kind)

  def ad = flash[:cloud_ad]

  JSON_ACCEPT = {"Accept" => "application/json"}.freeze

  test "ads show unless HIDE_FACTORIN_CLOUD_ADS is truthy" do
    assert CloudAds.shown?({})
    assert CloudAds.shown?({"HIDE_FACTORIN_CLOUD_ADS" => ""})
    assert CloudAds.shown?({"HIDE_FACTORIN_CLOUD_ADS" => "false"})
    refute CloudAds.shown?({"HIDE_FACTORIN_CLOUD_ADS" => "true"})
    refute CloudAds.shown?({"HIDE_FACTORIN_CLOUD_ADS" => "1"})
  end

  test "a Word document and a PDF are what the hosted edition imports" do
    assert CloudAds.imported_there?("Report.docx")
    assert CloudAds.imported_there?("Scan.PDF")
    refute CloudAds.imported_there?("notes.md")
    refute CloudAds.imported_there?("legacy.doc")
  end

  test "the import ad links to pricing" do
    toast = CloudAds.import_ad(["Report.pdf"])

    assert_equal "Report.pdf was stored as a file. FactorIn Cloud imports Word documents and PDFs as notes.", toast[:description]
    assert_equal({text: "FactorIn Cloud", url: "https://factor.in/pricing/"}, toast[:link])
    assert_nil CloudAds.import_ad([])
  end

  test "a PDF on the note form is stored and the ad shows" do
    assert_difference -> { @library.content_items.where(kind: "attachment").count }, 1 do
      post upload_url("note"), params: {files: [file("Report.pdf")]}
    end

    assert_match(/\AReport\.pdf was stored as a file\. FactorIn Cloud imports/, ad["description"] || ad[:description])
  end

  test "a Word document on the note form shows the ad too" do
    post upload_url("note"), params: {files: [file("Report.docx")]}

    assert ad.present?
  end

  test "the ad shows on the next page, linked to pricing" do
    post upload_url("note"), params: {files: [file("Report.pdf")]}
    follow_redirect!

    assert_select "a[href=?]", "https://factor.in/pricing/", text: "FactorIn Cloud"
  end

  test "with the ads hidden, nothing shows" do
    CloudAds.stub(:shown?, false) do
      post upload_url("note"), params: {files: [file("Report.pdf")]}
    end

    assert_nil ad
  end

  test "a markdown-only batch never shows it" do
    post upload_url("note"), params: {files: [file("plan.md", "# Plan", "text/markdown")]}

    assert_nil ad
  end

  test "the prompt form shows it too" do
    post upload_url("prompt"), params: {files: [file("Report.pdf")]}

    assert ad.present?
  end

  test "the attachment form shows it too" do
    post library_root_url(@library.slug, kind: "attachment"), params: {files: [file("Report.docx")]}

    assert ad.present?
  end

  test "a folder's upload shows it once, on its last batch, for every batch's documents" do
    post library_upload_folder_url(@library.slug), headers: JSON_ACCEPT, params: {
      files: {"0" => {path: "Box/Report.pdf", file: file("Report.pdf")}}
    }
    assert_nil ad

    post library_upload_folder_url(@library.slug), headers: JSON_ACCEPT, params: {
      last_batch: "1",
      files: {"0" => {path: "Box/Scan.docx", file: file("Scan.docx")}}
    }
    assert_match(/Report\.pdf and Scan\.docx were stored as files/, ad["description"] || ad[:description])
  end

  test "a folder's upload with no document says nothing" do
    post library_upload_folder_url(@library.slug), headers: JSON_ACCEPT, params: {
      last_batch: "1",
      files: {"0" => {path: "Box/plan.md", file: file("plan.md", "# Plan", "text/markdown")}}
    }

    assert_nil ad
  end

  test "the note form's hint is the engine's, and its ad is under the drop zone" do
    get library_root_url(@library.slug, mode: "new", kind: "note")

    assert_response :success
    assert_includes response.body, "Markdown becomes a note; anything else is stored as an attachment."
    assert_select "form aside[data-cloud-ad='note_form'] a[href=?]", CloudAds::PRICING_URL
  end

  test "the prompt form has no ad of its own" do
    get library_root_url(@library.slug, mode: "new", kind: "prompt")

    assert_response :success
    assert_select "aside[data-cloud-ad]", count: 0
  end

  def page(path) = LibraryPathBuilder.page_path(path, library: @library.slug)

  test "every place on a page has its ad, linked to pricing, and nil with the ads hidden" do
    CloudAds::PLACES.each do |place|
      ad = CloudAds.ad(place)
      assert ad.title.present?
      assert ad.message.present?
      assert_equal CloudAds::PRICING_URL, ad.url
    end
    CloudAds.stub(:shown?, false) do
      assert_nil CloudAds.ad(:prompt_run)
    end
    assert_raises(ArgumentError) { CloudAds.ad(:nowhere) }
  end

  test "a mirror's page says the hosted edition saves its changes to GitHub, and how to move there" do
    mirror = create_folder!(library: @library, name: "Docs")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")

    get page(mirror.path)

    assert_response :success
    assert_select "aside[data-cloud-ad='mirror_write'] a[href=?]", CloudAds::PRICING_URL
    assert_includes response.body, "Writable GitHub mirrors"
    assert_select "[data-mirror-settings] span[role=switch][aria-checked=false][aria-disabled=true]",
      text: "", count: 2 # Sync nightly, and Save changes to GitHub
    assert_includes response.body, "Save changes to GitHub"
    assert_includes response.body, "Export this library from its settings and import it there"
  end

  test "a prompt's page says an agent runs it there, and a note's says nothing" do
    create_prompt!(library: @library, name: "Brief.md", body: "Write it")
    create_note!(library: @library, name: "Plan.md", body: "Ship it")

    get page("Brief.md")
    assert_select "aside[data-cloud-ad='prompt_run']"

    get page("Plan.md")
    assert_select "aside[data-cloud-ad]", count: 0
  end

  test "a skill's page says an agent reaches its APIs there" do
    create_skill!(library: @library, name: "release-notes")

    get page("release-notes")

    assert_select "aside[data-cloud-ad='integrations']"
  end

  test "Access tokens says ChatGPT connects there" do
    get access_tokens_path

    assert_select "aside[data-cloud-ad='chatgpt']" do
      assert_select "a[href=?]", CloudAds::PRICING_URL
    end
  end

  test "People shows its admin the team's usage there, and nobody else" do
    get library_members_path(@library.slug)
    assert_select "aside[data-cloud-ad='team_usage']"

    reader = create_user!("reader")
    @library.library_memberships.create!(user: reader, role: "viewer")
    sign_in reader
    get library_members_path(@library.slug)
    assert_response :success
    assert_select "aside[data-cloud-ad]", count: 0
  end

  test "a new mirror's form says the hosted edition mirrors private repositories, unless this server has a token" do
    with_env("GH_TOKEN" => nil) { get library_new_folder_url(@library.slug, form: "mirror") }
    assert_select "[data-mirror-source-notice] aside[data-cloud-ad='private_mirrors']" do
      assert_select "a[href=?]", CloudAds.readme_url("mirroring-private-repositories"), text: "Add a GitHub token"
      assert_select "a[href=?]", CloudAds::PRICING_URL
    end

    with_env("GH_TOKEN" => "ghp_test") { get library_new_folder_url(@library.slug, form: "mirror") }
    assert_select "aside[data-cloud-ad]", count: 0
  end

  test "an ad's help links to a section the README has" do
    readme = File.read(Rails.root.join("README.md"))
    CloudAds::HELP.each_value do |anchor|
      heading = readme.lines.find { it.start_with?("#") && it.sub(/\A#+\s*/, "").strip.downcase.tr(" ", "-") == anchor }
      assert heading, "README.md has no section ##{anchor}"
    end
  end

  test "the invite form says the hosted edition emails invitations, unless this server sends email" do
    with_env("SMTP_ADDRESS" => nil) { get new_library_invitation_path(@library.slug) }
    assert_select "[data-invitation-intro] aside[data-cloud-ad='invitation_email']" do
      assert_select "a[href=?]", CloudAds.readme_url("sending-email"), text: "Add an email provider"
      assert_select "a[href=?]", CloudAds::PRICING_URL
    end

    with_env("SMTP_ADDRESS" => "smtp.example.com") { get new_library_invitation_path(@library.slug) }
    assert_select "aside[data-cloud-ad]", count: 0
  end

  test "a library's settings say its export moves it to the hosted edition" do
    get library_settings_path(@library.slug)

    assert_select "[data-settings-notice] aside[data-cloud-ad='move_library']"
  end

  test "Server says the hosted edition runs it" do
    @user.update!(admin: true)
    get server_path

    assert_select "aside[data-cloud-ad='hosting']"
  end

  test "with the ads hidden, no page shows one" do
    create_prompt!(library: @library, name: "Brief.md", body: "Write it")

    CloudAds.stub(:shown?, false) { get page("Brief.md") }

    assert_response :success
    assert_select "aside[data-cloud-ad]", count: 0
  end

  private

  def with_env(values)
    saved = values.keys.index_with { ENV[it] }
    values.each { |key, value| ENV[key] = value }
    yield
  ensure
    saved.each { |key, value| ENV[key] = value }
  end
end
