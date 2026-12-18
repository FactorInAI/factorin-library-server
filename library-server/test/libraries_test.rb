require "test_helper"

# Making a library (LibrariesController): whoever makes it is its admin, and a
# signed-in person who reaches no library is sent to make one.
class LibrariesTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("maker")
    sign_in @user
  end

  test "somebody who reaches no library is sent to make one" do
    get root_path

    assert_redirected_to new_library_path
  end

  test "making a library makes its maker an admin and lands there" do
    get new_library_path
    assert_response :success

    post libraries_path, params: {library: {name: "Field notes"}}

    library = Library.find_by!(name: "Field notes")
    assert_redirected_to library_root_path(library.slug)
    assert library.library_memberships.find_by!(user: @user).admin?

    get root_path
    assert_redirected_to library_root_path(library.slug)
  end

  test "a library needs a name" do
    post libraries_path, params: {library: {name: ""}}

    assert_response :unprocessable_content
  end
end
