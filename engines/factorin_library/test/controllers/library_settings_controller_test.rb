# frozen_string_literal: true

require "test_helper"

# A library's settings (LibrarySettingsController), an admin's: its name, its
# address, its export and an import. A member and a custom member are refused.
class LibrarySettingsControllerTest < ActionDispatch::IntegrationTest
  # A library closed to writes, which is a host's to say (Library#read_only?):
  # here, the libraries named for the length of a test.
  module ClosedSettings
    mattr_accessor :ids, default: []

    def read_only? = ClosedSettings.ids.include?(id) || super
  end
  Library.prepend(ClosedSettings) unless Library <= ClosedSettings

  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Old name", owner: @admin)
  end

  def assert_refused
    assert_includes [302, 303, 404], response.status, "expected a refusal, got #{response.status}"
  end

  test "an admin renames the library and changes its address" do
    sign_in @admin
    get library_settings_path(@library.slug)
    assert_response :success
    assert_select "form[data-library-settings] input[name='library[slug]'][value=?]", @library.slug
    # A new slug changes every address on the page, so the form leaves any
    # frame it was opened in.
    assert_select "form[data-library-settings][data-turbo-frame='_top']"

    new_slug = "new-address-#{SecureRandom.hex(3)}"
    patch library_settings_path(@library.slug), params: {library: {name: "New name", slug: new_slug}}

    assert_redirected_to library_settings_path(new_slug)
    assert_equal ["New name", new_slug], [@library.reload.name, @library.slug]

    get library_root_path(new_slug)
    assert_response :success
  end

  test "a reserved or blank address is refused, and the form posts to the address the library still has" do
    sign_in @admin

    patch library_settings_path(@library.slug), params: {library: {name: "Kept", slug: "settings"}}
    assert_response :unprocessable_content
    assert_select "form[action=?]", library_settings_path(@library.slug)

    patch library_settings_path(@library.slug), params: {library: {name: "Kept", slug: ""}}
    assert_response :unprocessable_content
    assert_equal "Old name", @library.reload.name
  end

  test "an admin exports the library as a ZIP" do
    create_note!(library: @library, name: "Plan.md", body: "Ship it")
    sign_in @admin

    get library_export_path(@library.slug)

    assert_response :success
    assert_equal "application/zip", response.media_type
    assert_match(/#{@library.slug}-export\.zip/, response.headers["Content-Disposition"])
  end

  test "an admin imports a library's export, and a ZIP that is not one is refused" do
    source = create_library!(name: "Elsewhere", owner: @admin)
    create_note!(library: source, folder: create_folder!(library: source, name: "Notes"), name: "Moved.md", body: "Came along")
    archive = LibraryExporter.new(library: source).call
    sign_in @admin

    post library_import_path(@library.slug),
      params: {archive: Rack::Test::UploadedFile.new(StringIO.new(archive), "application/zip", original_filename: "export.zip")}

    assert_redirected_to library_root_path(@library.slug)
    assert_equal "Imported 1 file and no mirrors.", flash[:notice]
    assert @library.content_items.active.exists?(name: "Moved.md")

    require "zip"
    plain = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("loose/a.md")
      zip.write("A")
    end.string
    post library_import_path(@library.slug),
      params: {archive: Rack::Test::UploadedFile.new(StringIO.new(plain), "application/zip", original_filename: "plain.zip")}

    assert_redirected_to library_settings_path(@library.slug)
    assert_match(/not a library export/, flash[:alert])
  end

  # An import writes what the library holds, so it is refused as every other
  # write is; the name and address are still the admin's to change.
  test "a closed library's import writes nothing, and its form is not drawn" do
    source = create_library!(name: "Elsewhere", owner: @admin)
    create_note!(library: source, name: "Moved.md", body: "Came along")
    create_folder!(library: source, name: "Docs")
      .create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")
    archive = LibraryExporter.new(library: source).call
    ClosedSettings.ids = [@library.id]
    sign_in @admin

    get library_settings_path(@library.slug)
    assert_response :success
    assert_select "form[data-library-settings]"
    assert_select "input[name='archive']", count: 0

    post library_import_path(@library.slug),
      params: {archive: Rack::Test::UploadedFile.new(StringIO.new(archive), "application/zip", original_filename: "export.zip")}

    assert_not @library.content_items.active.exists?(name: "Moved.md")
    assert_not @library.folders.active.exists?(name: "Docs")

    patch library_settings_path(@library.slug), params: {library: {name: "Still renamed", slug: @library.slug}}
    assert_equal "Still renamed", @library.reload.name
  ensure
    ClosedSettings.ids = []
  end

  test "a member and a custom member are refused" do
    member = create_user!("member")
    add_member!(@library, member, role: "member")
    custom = create_user!("custom")
    grant!(custom, create_folder!(library: @library, name: "Shelf"))

    [member, custom].each do |person|
      sign_in person

      get library_settings_path(@library.slug)
      assert_refused
      patch library_settings_path(@library.slug), params: {library: {name: "Taken"}}
      assert_refused
      get library_export_path(@library.slug)
      assert_refused
      post library_import_path(@library.slug)
      assert_refused
    end
    assert_equal "Old name", @library.reload.name
  end
end
