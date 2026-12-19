require "application_system_test_case"

# A folder chosen through the New folder page's picker, sent in batches with
# its shape kept (folder_upload.js through upload_progress_controller).
class UploadAFolderTest < ApplicationSystemTestCase
  test "a folder chosen on the New folder page arrives with its shape" do
    owner = create_user!("owner")
    library = create_library!(name: "Field notes", owner: owner)

    Dir.mktmpdir do |tmp|
      root = File.join(tmp, "Lumen Brain")
      FileUtils.mkdir_p(File.join(root, "Meetings"))
      File.write(File.join(root, "Inbox.md"), "# Inbox\n")
      File.write(File.join(root, "Meetings", "Kickoff.md"), "# Kickoff\n")

      sign_in_through_the_page(owner)
      visit library_new_folder_path(library.slug)
      find("input[type=file][webkitdirectory]", visible: :all, wait: 10).send_keys(root)
      find("form[data-controller~=upload-progress] [type=submit]").click

      assert_text "Inbox", wait: 15
    end

    lumen = Folder.find_by!(library: library, parent_id: nil, name: "Lumen Brain")
    assert ContentItem.exists?(library: library, folder: lumen, name: "Inbox.md")
    assert ContentItem.exists?(library: library, folder: lumen.children.find_by!(name: "Meetings"), name: "Kickoff.md")
  end
end
