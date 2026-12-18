# frozen_string_literal: true

require "base64"
require "tmpdir"

module FactorinLibrary
  # What the engine's tests (engines/factorin_library/test) build their
  # records with, written once on shared code. Every host runs those tests
  # against its own database, and the hosts' users tables differ, so no
  # fixture can be shared: an engine test names no fixture and builds what it
  # needs here.
  #
  # Each host's test helper requires this file and includes, in every
  # ActiveSupport::TestCase, its own FactorinLibrary::TestHost beside it.
  # TestHost is the host's half and answers:
  #
  #   create_login!(email:)           a login (the host's User)
  #   create_library!(name:, owner:)  a library the host leaves open to
  #                                   writes, its owner its first admin
  #   integration_reference           an integration reference as a file
  #                                   writes it ({"catalog" => "https://…"}),
  #                                   naming one the host knows if it has
  #                                   integrations at all
  #   sign_in(user)                   in a request test, the session the
  #                                   host's pages read
  #   issue_secret!(user:, scopes:)   a bearer secret the host's MCP
  #                                   endpoint takes, for `user`, granting
  #                                   `scopes` ("content:read" and the rest)
  #   mcp_endpoint                    where that endpoint is: {host:, path:},
  #                                   the host nil for the test default
  #
  # Two more it may answer, whose defaults below suit a host that routes
  # the engine's pages and its own sign-in as the engine expects:
  #
  #   layout_page_path(library)       in a request test, a page the host
  #                                   draws in the engine's layout, for a
  #                                   member of `library`: the library's own
  #   sign_in_page_path               where the host sends a visitor who is
  #                                   not signed in: its login route
  #
  # How a request becomes a login (a token, its scopes, a session) is each
  # host's own, and each tests it in its own suite.
  #
  # Add a builder when a test needs one, not before.
  module TestBuilders
    # Unique per call, so a host's own fixtures never collide with a login
    # made here.
    def email_for(name) = "#{name}-#{SecureRandom.hex(4)}@example.com"

    def create_user!(name = "person") = create_login!(email: email_for(name))

    def layout_page_path(library) = library_root_path(library.slug)

    def sign_in_page_path = login_path

    def create_folder!(library:, name:, parent: nil, **attributes)
      Folder.create!(library: library, parent: parent, name: name, **attributes)
    end

    # A note through NoteManager, as every surface writes one. The author
    # defaults to one of the library's admins. Answers the Note.
    def create_note!(library:, name: "Note", body: "Body", folder: nil, user: nil, source: "api", **options)
      NoteManager.create!(library: library, folder: folder, name: name, body: body,
        user: user || library.admins.first, source: source, **options)
    end

    # A prompt through PromptManager. Answers the Prompt.
    def create_prompt!(library:, name: "Prompt", body: "Body", folder: nil, user: nil, source: "api", **options)
      PromptManager.create!(library: library, folder: folder, name: name, body: body,
        user: user || library.admins.first, source: source, **options)
    end

    # A skill: a folder of kind "skill" with its SKILL.md. Saving SKILL.md
    # indexes the skill and records its version. `integrations` are the
    # integration references its SKILL.md declares. Answers the folder.
    def create_skill!(library:, name:, parent: nil, description: "A skill for tests", body: "Follow these steps.",
      user: nil, integrations: [])
      skill = create_folder!(library: library, parent: parent, name: name, kind: "skill")
      extra = integrations.any? ? requirements_frontmatter(integrations: integrations) : {}
      manifest = SkillMd.build(name: name, description: description, body: body, extra_frontmatter: extra)
      create_note!(library: library, folder: skill, name: SkillMd::FILENAME, body: manifest, user: user)
      skill.reload
    end

    # A file's frontmatter carrying a requirement declaration: the
    # integration references and skill paths given, or `declaration` as the
    # text to carry whatever it says.
    def requirements_frontmatter(integrations: [], skills: [], declaration: nil)
      declaration ||= RequirementsDeclaration.build(integrations: integrations, skills: skills)
      {"metadata" => {RequirementsDeclaration::KEY => declaration}}
    end

    # A prompt that declares what it requires (requirements_frontmatter).
    # Answers the Prompt.
    def create_requiring_prompt!(library:, name:, folder: nil, user: nil, **declaration)
      create_prompt!(library: library, name: name, folder: folder, user: user, body: "Do the thing.",
        user_frontmatter: requirements_frontmatter(**declaration))
    end

    # A 1×1 PNG: bytes that are not text, so an attachment of them is stored
    # rather than kept in its payload.
    def sample_png = Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")

    # An attachment through AttachmentManager, its bytes on the host's
    # configured storage. A PNG by default, because binary is the stored case;
    # pass bytes: and content_type: for a text one. Answers the Attachment.
    def create_attachment!(library:, name: "diagram.png", bytes: nil, content_type: "image/png",
      folder: nil, user: nil, source: "editor")
      bytes ||= sample_png
      AttachmentManager.create!(library: library, folder: folder, name: name,
        user: user || library.admins.first, io: StringIO.new(bytes), byte_size: bytes.bytesize,
        content_type: content_type, source: source)
    end

    # The host's attachment storage swapped for `adapter` for the length of
    # the block, and put back after, even when the block raises. A disk serves
    # transfers at `disk_transfer_url` meanwhile, none unless it is given,
    # whatever the environment or the host set.
    def with_storage(adapter, disk_transfer_url: nil)
      config = FactorinLibrary.config
      original = [config.storage, config.disk_transfer_url]
      config.storage = adapter
      config.disk_transfer_url = disk_transfer_url
      yield
    ensure
      config.storage, config.disk_transfer_url = original
    end

    # The block run on a disk store of its own, emptied after: for a test of
    # bytes this host serves itself, which a bucket would hand to a presigned
    # URL instead, whatever store the run configures.
    def with_disk_storage(&)
      Dir.mktmpdir("factorin-storage") { |root| with_storage(Storage::Disk.new(root: root), &) }
    end

    # An S3 adapter on the S3-compatible store FACTORIN_TEST_S3_ENDPOINT
    # names (the S3 test store in CI), with its bucket made if it is missing, or nil when
    # the run names none: a test that needs one skips without it. Credentials
    # are the test store's own (FACTORIN_TEST_S3_ACCESS_KEY_ID and
    # FACTORIN_TEST_S3_SECRET_ACCESS_KEY), so a run never signs with a real
    # account's.
    def s3_test_storage
      endpoint = ENV["FACTORIN_TEST_S3_ENDPOINT"].presence
      return nil unless endpoint

      bucket = ENV["FACTORIN_TEST_S3_BUCKET"].presence || "factorin-test"
      adapter = Storage::S3.new(bucket: bucket, client: s3_test_client(endpoint))
      begin
        adapter.client.create_bucket(bucket: bucket)
      rescue Aws::S3::Errors::BucketAlreadyOwnedByYou, Aws::S3::Errors::BucketAlreadyExists
        # Made by an earlier test.
      end
      adapter
    end

    # The test store's client, path-style, as a store at a bare host addresses a bucket.
    def s3_test_client(endpoint)
      require "aws-sdk-s3"
      Aws::S3::Client.new(
        endpoint: endpoint, region: ENV["FACTORIN_TEST_S3_REGION"].presence || "us-east-1", force_path_style: true,
        access_key_id: ENV.fetch("FACTORIN_TEST_S3_ACCESS_KEY_ID", "factorin-test"),
        secret_access_key: ENV.fetch("FACTORIN_TEST_S3_SECRET_ACCESS_KEY", "factorin-test-secret")
      )
    end

    # The test's own S3 store, or a skip naming the variable that gives it one.
    def require_s3_test_storage
      s3_test_storage || skip("no S3-compatible store to test against: set FACTORIN_TEST_S3_ENDPOINT (bin/s3-test-store starts one)")
    end

    # A credential as a host's bearer seam answers one
    # (FactorinLibrary.config.authenticate_bearer), granting `scopes` and
    # nothing else, for a tool test that makes no request. Its audit_id is its
    # own unless one is given, so two are metered apart (Mcp::ReadBudget).
    BearerCredential = Data.define(:user, :scopes, :audit_id) do
      def initialize(user:, scopes:, audit_id: SecureRandom.uuid) = super

      def can?(scope) = scopes.include?(scope)
    end

    def bearer_credential(user, scopes: %w[content:read content:write], **options)
      BearerCredential.new(user: user, scopes: scopes, **options)
    end

    # The context an endpoint hands every MCP tool (FactorinLibrary::ToolContext),
    # for `user` through a bearer_credential granting `scopes`, reaching every
    # library the user does. `options` are the context's own (audit:,
    # content_scope:); `credential:` replaces the one built here.
    def tool_context(user, scopes: %w[content:read content:write], credential: nil, **options)
      FactorinLibrary::ToolContext.new(current_user: user,
        credential: credential || bearer_credential(user, scopes: scopes), **options)
    end

    # A tool's answer as the model reads it: its first content block's text.
    def response_text(response) = response.content.first[:text]

    # A membership of `user` in `library`. Answers the LibraryMembership.
    def add_member!(library, user, role: "member")
      LibraryMembership.create!(library: library, user: user, role: role)
    end

    # In a request test, the Accept header a Turbo form submit and a page's
    # fetches send, asking for a stream.
    def turbo_headers = {"Accept" => "text/vnd.turbo-stream.html, text/html"}

    # In a request test, that the response sends the caller to `path` by
    # whichever route the request takes: a stream carrying the destination, or
    # a redirect. It says where a write went, not how it said so.
    def assert_navigates_to(path)
      if response.media_type == "text/vnd.turbo-stream.html"
        assert_response :success
        assert_includes response.body, ERB::Util.html_escape(path)
      else
        assert_redirected_to path
      end
    end

    # A role on `folder` for `user`: their membership of the folder's
    # library (made with `library_role`, custom by default, if they have
    # none) and the LibraryGrant on it. Answers the grant.
    def grant!(user, folder, role: "viewer", library_role: "custom")
      library = folder.library
      membership = LibraryMembership.find_by(library: library, user: user) || add_member!(library, user, role: library_role)
      LibraryGrant.create!(library: library, library_membership: membership, folder: folder, role: role)
    end
  end
end
