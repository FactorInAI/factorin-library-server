require "test_helper"

# A library's People page on this server, with nothing of a host's added to
# it: the engine's columns and nothing else, so no empty column is left where
# a host's would be.
class PeopleTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Commons", owner: @admin)
    add_member!(@library, create_user!("member"), role: "viewer")
  end

  test "the list draws the engine's columns and no other" do
    sign_in @admin

    get library_members_path(@library.slug)

    assert_response :success
    assert_select "[data-members] thead th", count: 4
    assert_select "[data-members] tbody tr[data-member]" do |rows|
      rows.each { |row| assert_select row, "td", count: 4 }
    end
  end

  test "the header links People, and the switcher the other library" do
    other = create_library!(name: "Annex", owner: create_user!("owner"))
    add_member!(other, @admin, role: "viewer")
    sign_in @admin

    get library_root_path(@library.slug)

    assert_select "[data-library-nav] a[href=?]", library_members_path(@library.slug), text: "People"
    assert_select "[data-library-switcher] [data-library-switch=?]", other.slug
  end

  # The way to another library, for somebody with one library or several.
  test "the switcher ends with New library, with or without another library" do
    sign_in @admin

    get library_root_path(@library.slug)
    assert_select "[data-library-switcher] a[href=?]", new_library_path, text: "New library"
    assert_select "[data-library-switcher] [data-library-switch]", count: 0

    add_member!(create_library!(name: "Annex", owner: create_user!("owner")), @admin, role: "viewer")
    get library_root_path(@library.slug)
    assert_select "[data-library-switcher] .border-t a[href=?]", new_library_path, text: "New library"
  end

  # Sent only with SMTP_ADDRESS (FactorinLibrary.config.sends_mail); without
  # it the invitation is made and its link copied from People.
  test "an invitation's email is sent where the server sends email, and not otherwise" do
    sign_in @admin
    invite = ->(name) { post library_invitations_path(@library.slug), params: {invitation: {name: name, email: email_for(name), role: "member"}} }

    with_smtp("smtp.example.com") do
      assert_emails(1) { perform_enqueued_jobs { invite.call("ada") } }
    end
    with_smtp(nil) do
      assert_emails(0) { perform_enqueued_jobs { invite.call("bea") } }
    end
    assert_equal 2, LibraryInvitation.where(library: @library).count
  end

  private

  def with_smtp(address)
    saved = ENV["SMTP_ADDRESS"]
    ENV["SMTP_ADDRESS"] = address
    yield
  ensure
    ENV["SMTP_ADDRESS"] = saved
  end
end
