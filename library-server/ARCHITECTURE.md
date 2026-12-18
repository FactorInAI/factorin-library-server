# How the library server is built

This document is for working on the server. [README.md](README.md) is for running it.

The server is a small Rails app around the FactorIn library core, the `factorin_library` engine in `engines/factorin_library`. The engine is the library: libraries and their people, folders, notes, prompts, skills and attachments, their versions, who may read and write what, GitHub mirrors, search, links, the pages and the MCP tools. The server supplies what the engine asks of a host: sign-in, access tokens, a job queue and its configuration.

## The engine

The engine is a path gem the server's `Gemfile` names. It is a plain `Rails::Engine` without `isolate_namespace`, so its classes keep their top-level names and tables, and its `app/` directories autoload and reload like the server's own.

- `app/` holds the models, services, controllers, components and views.
- `lib/factorin_library/` holds the configuration (`FactorinLibrary.config`), the storage adapters, the test builders and the rake tasks (`mirrors:sync`, `requirements:rebuild`, `links:rebuild`).
- `config/locales/` holds every string a person reads, one file per area. Translate the server there.
- `config/importmap.rb` pins its scripts, all vendored, none on a CDN.
- `db/migrate/` builds the library's tables.
- `test/` holds the engine's tests.

The engine keeps no session and names no host. A host frames its pages with the engine's layout and adds to it through load hooks and the settings below. This server's additions are its sign-in pages, its Access tokens and Server pages, and its Cloud notes (`CloudAds`, `config/initializers/cloud_ads.rb`), which load hooks place on the engine's pages.

## What the server supplies

| The engine asks for | The server's |
|---|---|
| `ApplicationRecord`, `ApplicationJob` | `app/models/application_record.rb`, `app/jobs/application_job.rb` |
| A login, `User`, including `LibraryMember` | `app/models/user.rb`, with `has_secure_password` |
| The parent of the engine's controllers, answering `current_user`, `authenticated?` and `request_authentication` | `ApplicationController` with `Authentication`, Rails's own generator's shape: a `Session` row a signed cookie names |
| The routes the header links to: `login`, `session` and, for an invitation, `signup` | `config/routes.rb` |
| A credential for MCP, and what authenticates one (`authenticate_bearer`) | `AccessToken`, kept as a digest |
| The grants a token can carry (`api_token_scopes`) | `content`, read and write |
| The MCP endpoint | `McpController`, at `/mcp` |
| Making a library | `LibrariesController` |
| Mail for an invitation, and whether any is sent (`sends_mail`) | SMTP from the environment, only when `SMTP_ADDRESS` is set |
| A stylesheet that imports the engine's after Tailwind and its two plugins | `app/assets/tailwind/application.css` |

The rest of the engine's settings are answered in `config/initializers/factorin_library.rb`, and every one the server leaves alone keeps the engine's default:

- `git_token`: what a mirror's sync authenticates with. The default reads `GH_TOKEN`, and without it only public repositories are mirrored.
- `mirror_writer`: what saves a change under a mirror to GitHub. None, so a mirror here is read-only.
- `storage`, `disk_transfer_url`: where an attachment's bytes are kept, and where a disk hands out upload and download URLs (see the README's "Attachment storage").
- The seven size limits, each read from its `FACTORIN_*` variable.
- `app_host`, `icon_host`, `reserved_slugs`, `mcp_allowed_origins`, `mail_from`.
- `Library#read_only?`: the one restriction a host may add. The server adds none.

## MCP

`POST /mcp` serves the library's tools to an AI app holding one of the server's access tokens, over every library the token's person belongs to: list libraries, list a library, search, list skills, read, a file's history and links, create, write, write an attachment, move and archive. A write needs the `content:write` grant and a role in the library that writes there.

The endpoint is stateless Streamable HTTP, one JSON-RPC request in and one JSON response out; GET and DELETE answer 405. A request without one of the server's tokens is a 401, a tool the token has no grant for a 403 `insufficient_scope`, and a browser page on another site a 403.

An attachment is written inline up to `FACTORIN_MCP_INLINE_BYTES`. Where the storage mints upload URLs, the tool also hands back one for a file of any size up to the library's limit: a presigned URL on S3, and on disk one the server serves at `/storage`. A read hands back a download URL the same way for a file too large to inline.

## The database

The engine's migrations build the library's tables, and the server's one migration, `db/migrate/20261106000000_create_library_server.rb`, builds its own: `users`, `sessions`, `access_tokens` and Solid Queue's. Every `user_id` in the library's tables points at `users`, so the server's migration runs first.

| Tables | Built by |
|---|---|
| `libraries`, `library_memberships`, `library_invitations`, `library_slug_redirects`, `library_grants`, `folders`, `content_items`, `content_versions`, `skill_versions`, `content_requirements`, `content_links`, `content_search_documents`, `git_sources`, the note, prompt, attachment and skill indexes | the engine |
| `users`, `sessions`, `access_tokens`, `solid_queue_*` | the server |

A change to a library table is a new migration in `engines/factorin_library/db/migrate`. `FactorinLibrary::CoreSchema` builds the engine's migrations into a scratch schema and compares every column, index and constraint with the server's tables, and `CoreSchemaTest` fails on any difference. `db/schema.rb` is edited by hand to what the migrations build, since the server keeps no development database that outlives a test run.

## Tests

From `library-server/`:

```bash
bundle install
RAILS_ENV=test bin/rails db:prepare
bin/rails test
```

`bin/rails test` runs the server's tests and every engine test (`config/boot.rb` adds them), against the server's own database. One engine test runs alone by its path: `bin/rails test ../engines/factorin_library/test/models/note_test.rb`.

- **Offline.** `test/support/no_outbound.rb` refuses every connection off this machine.
- **Builders, not fixtures.** An engine test builds what it needs with `FactorinLibrary::TestBuilders` (`create_user!`, `create_folder!`, `create_note!`, `create_skill!`, `grant!` and others). The server's `test/test_helper.rb` supplies the rest as `FactorinLibrary::TestHost`: `create_login!`, `create_library!` and `sign_in`.
- **The contract.** `engines/factorin_library/test/library_contract_test.rb`, `mcp_contract_test.rb` and the controller tests beside them walk the library's pages and its MCP tools end to end: making, revising, rolling back and archiving each kind, roles and folder grants, search, attachments on disk and on S3.
- **In a browser.** `bin/rails test test/system` signs in and edits a note in headless Chrome, and fails if a page loads anything from another host.
- **A real mirror.** `bin/rails test test/live` syncs `FactorInAI/factorin-mirror-fixture` from GitHub, with `GH_TOKEN` and `FACTORIN_LIVE_MIRROR` set.
- **S3.** Set `FACTORIN_TEST_S3_*` to run the storage tests against an S3-compatible store as well.
