# frozen_string_literal: true

require "test_helper"

module NewContent
  # The one interstitial behind every "New …". These are the rules it applies
  # whatever kind reaches it, stated once so the six callers do not each have
  # to be read to know them.
  class PageComponentTest < ViewComponent::TestCase
    def upload(**overrides)
      defaults = {url: "/up", field_name: "files[]", hint: "Drop files here"}
      NewContent::PageComponent::Upload.new(**defaults.merge(overrides))
    end

    def action(label = "Create a note")
      NewContent::PageComponent::Action.new(path: "/new", label: label, description: "…")
    end

    # The bar says where the thing will land, not which form you are standing
    # in, and ends in the name the thing has until somebody types one. Not in
    # "*", which reads as a glob to a developer and as nothing to anyone else.
    test "the path bar names the destination folder and the untitled thing in it" do
      render_inline NewContent::PageComponent.new(
        heading: "New note", destination_path: "Docs/Nested", placeholder: "Untitled note.md"
      )
      assert_text "Docs/Nested/Untitled note.md"
    end

    # A leading slash is how the bar says "the root" when there is no folder
    # name to say it.
    test "the root is a leading slash, never a bare name" do
      render_inline NewContent::PageComponent.new(heading: "New note", placeholder: "Untitled note.md")
      assert_text "/Untitled note.md"
    end

    # A skill file's destination arrives as File.join(skill.path, "") when the
    # skill root is picked, which ends in a slash; the bar must not show "//".
    test "a destination with its own trailing slash does not double up" do
      render_inline NewContent::PageComponent.new(
        heading: "New file", destination_path: "Skills/my-skill/", placeholder: "Untitled file"
      )
      assert_text "Skills/my-skill/Untitled file"
      assert_no_text "//"
    end

    test "the placeholder is Untitled unless the kind says otherwise" do
      render_inline NewContent::PageComponent.new(heading: "New thing")
      assert_text "/Untitled"
    end

    test "with no upload there is no file input and no form" do
      render_inline NewContent::PageComponent.new(heading: "New folder", actions: [action("New blank folder")])

      assert_selector "input[type=file]", count: 0
      assert_selector "form", count: 0
      assert_text "New blank folder"
    end

    test "the drop zone posts to the upload url, staged into a real file input" do
      render_inline NewContent::PageComponent.new(
        heading: "New note",
        upload: upload(accept: "*/*", max_file_size: 1024)
      )

      assert_selector "form[action='/up'][enctype='multipart/form-data']"
      assert_selector "[data-controller='file-drop']"
      assert_selector "input[type=file][name='files[]'][multiple]", visible: :all
      # Never `required`: an sr-only control the browser refuses to focus makes
      # it refuse the submit, silently. upload_progress_controller says it.
      assert_selector "input[type=file][required]", count: 0, visible: :all
      assert_selector "input[type=file][data-max-file-size='1024']", visible: :all
      # The limit reaches the uploader as a value of its own, so it refuses an
      # oversized file before anything is sent.
      assert_selector "form[data-upload-progress-max-file-size-value='1024']"
      assert_selector "[data-upload-progress-target='bar']", visible: :all
    end

    test "a destination select is offered only when the caller gives one" do
      render_inline NewContent::PageComponent.new(heading: "New note", upload: upload)
      assert_selector "select", count: 0

      render_inline NewContent::PageComponent.new(
        heading: "New note",
        upload: upload(destination: NewContent::PageComponent::Destination.new(
          name: :folder_id, label: "Destination folder",
          options: [["(library root)", ""], ["Docs", "abc"]], selected: "abc"
        ))
      )
      assert_selector "input[type='hidden'][name='folder_id'][value='abc']", visible: :all
      assert_selector "li[role='option'][data-id='abc'][aria-selected='true']", visible: :all
    end

    # Bytes that go straight to object storage need the presign round trip;
    # library content never does, and must not advertise it.
    test "presign values are emitted only for the uploads that use them" do
      render_inline NewContent::PageComponent.new(heading: "New file", upload: upload)
      assert_selector "[data-upload-progress-presign-url-value]", count: 0

      render_inline NewContent::PageComponent.new(
        heading: "New file", upload: upload(presign_url: "/presign")
      )
      assert_selector "form[data-upload-progress-presign-url-value='/presign']"
    end

    test "the hint says what may be dropped and how big it may be" do
      assert_equal "Drop files here, or click to choose. Up to 25 MB each.",
        NewContent::PageComponent.hint(accepting: "files", max_bytes: 25.megabytes)
    end
  end
end
