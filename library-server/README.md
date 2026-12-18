# FactorIn library server

The FactorIn library, on a server you run: notes, prompts, skills and files in folders, every version kept, served over MCP to Claude, Codex, Cursor and any other AI app that connects with a token, and in the browser to the people you invite. It is a Rails 8 app with PostgreSQL and nothing else: its jobs run on Solid Queue in the same database, and attachments go on a disk or in an S3-compatible bucket.

- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Configuration](#configuration)
- [First run](#first-run)
- [Connecting an AI app](#connecting-an-ai-app)
- [Running in production](#running-in-production)
- [Upgrading](#upgrading)
- [Backup and restore](#backup-and-restore)
- [Development](#development)

[ARCHITECTURE.md](ARCHITECTURE.md) is for working on the server and the library core it runs.

## Requirements

- **Docker**, or Ruby (the version in `.ruby-version` at the repository's root) and git.
- **PostgreSQL 13 or later.** One database holds everything: the libraries, the logins and the job queue. The compose file runs one beside the server.
- **Memory.** The server is one process of about 150 MB, its jobs included, and Postgres beside it about 70 MB. 1 GB is the minimum and 2 GB is recommended.
- **A volume that outlives the container** for attachments, or an S3-compatible bucket ([Attachment storage](#attachment-storage)).
- **For production**, a domain name and a proxy in front that ends TLS (Caddy, Traefik, kamal-proxy, a load balancer). The server takes every request as HTTPS.

## Quick start

From the repository's root, with Docker:

```bash
docker compose up
```

Open http://localhost:3000 and create the first account ([First run](#first-run)). The compose file pulls the published image (`docker compose up --build` builds it from the checkout instead), starts Postgres beside it and serves plain HTTP on port 3000 (`DISABLE_SSL=true`), which is right for trying it on your own machine and wrong anywhere else: see [Running in production](#running-in-production).

Without compose, against a Postgres of your own:

```bash
docker run -d --name library -p 3000:3000 \
  -e DATABASE_URL=postgres://library:secret@db.example:5432/library_server \
  -e DISABLE_SSL=true \
  -v library-storage:/app/library-server/storage \
  ghcr.io/factorinai/factorin-library-server:latest
```

Each release is published as `ghcr.io/factorinai/factorin-library-server:<version>`, for amd64 and arm64; pin one on a server. To build the image yourself, from the repository's root: `docker build -f library-server/Dockerfile -t factorin-library-server .`

## Configuration

Everything is set by environment variables, read when the server starts: change one and restart. Signed in as the server's admin, **Server** in the account menu shows what each is set to.

**Required in production**

| Variable | |
|---|---|
| `DATABASE_URL` | The PostgreSQL database, such as `postgres://library:secret@db:5432/library_server`. The server creates its tables when it starts. |
| `LIBRARY_SERVER_HOST` | The name the server is reached at, such as `library.example.com`. Links in emails and the MCP address are built on it, and the server answers no other name (except its health check, `/up`). |
| `SECRET_KEY_BASE` | Signs sessions and upload links. Generate one with `openssl rand -hex 64`. Without it, the server makes one on its first start and keeps it on the storage volume, at `storage/secret_key_base`. Changing it signs everybody out. |

**Email**, for invitations and password resets. Without `SMTP_ADDRESS` nothing is sent: an invitation's link is copied by hand from People, and a password is reset from the command line ([Sending email](#sending-email)).

| Variable | |
|---|---|
| `SMTP_ADDRESS` | The SMTP server. |
| `SMTP_PORT` | 587 by default. |
| `SMTP_USERNAME`, `SMTP_PASSWORD` | Its login, if it asks for one. |
| `FACTORIN_MAIL_FROM` | Who email is from. `FactorIn <no-reply@LIBRARY_SERVER_HOST>` by default. |

**Connections**

| Variable | |
|---|---|
| `DISABLE_SSL` | `true` serves plain HTTP with no proxy in front, to try the server on your own machine. Never on a server others reach. |
| `PORT` | The port the server listens on, 3000 by default. |

**Attachments** ([Attachment storage](#attachment-storage) has the details)

| Variable | |
|---|---|
| `FACTORIN_STORAGE` | `disk` (the default) or `s3`. |
| `FACTORIN_STORAGE_ROOT` | disk: the directory, `storage/attachments` by default, on the image's volume. |
| `FACTORIN_S3_BUCKET`, `FACTORIN_S3_REGION`, `FACTORIN_S3_ENDPOINT`, `FACTORIN_S3_FORCE_PATH_STYLE` | s3: the bucket, its region (`us-east-1` by default), the URL of any S3-compatible store that is not AWS, and `true` for one that addresses a bucket by path, as MinIO does. |
| `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | s3: the store's credentials, or any other way the AWS SDK finds them. |
| `FACTORIN_DISK_TRANSFER_URL` | disk: where the server serves upload and download links, `https://LIBRARY_SERVER_HOST/storage` by default. |

**GitHub mirrors**

| Variable | |
|---|---|
| `GH_TOKEN` | A GitHub token that reads the repositories you mirror. Without it, only public repositories mirror ([Mirroring private repositories](#mirroring-private-repositories)). |

**Limits**, each with a default that suits most servers

| Variable | Default | |
|---|---|---|
| `FACTORIN_ATTACHMENT_MAX_BYTES` | 500 MB | The largest attachment. Keep it within what your proxy accepts. |
| `FACTORIN_VERSION_MAX_BYTES` | 10 MB | The largest note, prompt or skill file. |
| `FACTORIN_FOLDER_UPLOAD_MAX_BYTES` | 2 GB | Every file of one folder upload together. |
| `FOLDER_UPLOAD_MAX_FILES` | 2,000 | Files in one folder upload. |
| `LIBRARY_IMPORT_MAX_FILES` | 50,000 | Files in one library import. |
| `FACTORIN_MCP_INLINE_BYTES` | 8 MB | The largest attachment an AI app sends or receives inside a tool call; a larger one goes by link. |
| `MCP_MAX_READS_WARN`, `MCP_MAX_READS_ERROR`, `MCP_READ_WINDOW_MINUTES` | 20, 100, 10 | How many reads one AI app connection makes in a window before it is warned, then refused for a while. |

**Processes**

| Variable | |
|---|---|
| `RAILS_MAX_THREADS` | Threads per process, 5 by default. |
| `WEB_CONCURRENCY` | Web processes, 0 by default (one process). |
| `SOLID_QUEUE_IN_PUMA` | `false` leaves the jobs to `bin/jobs`, run beside the server with the same environment. |
| `SOLID_QUEUE_MODE`, `JOB_CONCURRENCY` | `fork` gives the jobs processes of their own inside the container, and `JOB_CONCURRENCY` sets how many. |
| `RAILS_LOG_LEVEL` | `info` by default. |

**Other**

| Variable | |
|---|---|
| `HIDE_FACTORIN_CLOUD_ADS` | `true` hides every mention of FactorIn Cloud ([below](#factorin-cloud)). |
| `FACTORIN_SOURCE_URL` | The source every page links to, this repository by default. A fork sets its own ([Source](#source)). |

## First run

The first time you open the server, it asks for the first account: your name, email, a password of at least 8 characters, and a name for your first library. That account is the server's admin, and the admin of that library. Once it exists, the page is gone.

Then:

- **People**, in the header, invites everyone else to the library, with a role each. The invitation is emailed, or its link copied from People by hand, and works for a week. Nobody signs up without one.
- **Access tokens**, in the account menu at the top right, connects an AI app ([below](#connecting-an-ai-app)).
- **Server**, in the same menu, shows how the server is configured.

A forgotten password is reset from the sign-in page, by email, or from the command line ([below](#command-line)).

Anyone signed in can make more libraries, and is the admin of each they make.

## Connecting an AI app

An AI app connects to `https://LIBRARY_SERVER_HOST/mcp` with an access token. Create one on **Access tokens**: give it a name, choose whether it may write, and how long it lasts. The token is shown once, with the MCP address and the command for Claude Code:

```bash
claude mcp add --transport http factorin https://library.example.com/mcp \
  --header "Authorization: Bearer <token>"
```

Cursor, VS Code and any other app that takes a server URL and a header connect the same way. A token reaches every library its person reaches, with their role in each, and stops working when it expires or is revoked from the same page.

## Running in production

Put the server behind a proxy that ends TLS for `LIBRARY_SERVER_HOST`, and leave `DISABLE_SSL` unset: the server takes every request as HTTPS, sets secure cookies and redirects plain HTTP. The proxy must allow a request body as large as `FACTORIN_ATTACHMENT_MAX_BYTES`, since an upload by link is one request. Its health check is `GET /up`, answered 200 over plain HTTP once the server has booted.

With the compose file, drop `DISABLE_SSL`, set `LIBRARY_SERVER_HOST` and a `POSTGRES_PASSWORD` of your own in a `.env` beside it, and put your proxy in front of port 3000. A deploy tool that starts the new release before stopping the old one (Kamal does) holds two at once for a moment, so a 1 GB host needs swap:

```bash
# Once, on a host with 1 GB: 2 GB of swap that survives a reboot.
fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
```

**Jobs.** A mirror's sync, a version's diff and an email are jobs, kept as rows in the same database by Solid Queue, so a restart loses none. They run as threads inside the web server's process (`config/puma.rb`), so the server is one process. The nightly mirror sync is a recurring task (`config/recurring.yml`), so the server needs no cron line for it.

## Upgrading

Start the new release's image in place of the old. The server applies any migration the release brings before it starts serving (`bin/docker-entrypoint` runs `bin/rails db:prepare`). Back up first: starting the old release does not undo a migration.

```bash
# with compose: set FACTORIN_VERSION in .env to the new release, then
docker compose pull && docker compose up -d
```

From source, run `bin/rails db:migrate` and `bin/rails assets:precompile` before restarting.

## Backup and restore

Two things hold a server's state, and a backup takes both, in this order:

1. **The database**, with everything but the attachments' bytes: libraries, people, every version of every note, prompt and skill file, the mirrors' records and the job queue.

   ```bash
   pg_dump --format=custom --no-owner --file=library-$(date +%F).dump "$DATABASE_URL"
   ```

2. **The attachment store**: the directory `FACTORIN_STORAGE_ROOT` names (`storage/attachments` by default, `/app/library-server/storage` on the image's volume), or the S3 bucket. Copy it after the dump, so every attachment the dump points at is in the copy (a file written in between is only an extra):

   ```bash
   tar -czf attachments-$(date +%F).tar.gz -C /app/library-server/storage attachments
   # or: aws s3 sync s3://<bucket>/libraries/ ./attachments-backup/libraries/
   ```

**Restoring** onto a stopped server: restore the attachments to the same place, then the database into an empty one, then start the server, which migrates it if the release is newer than the dump.

```bash
tar -xzf attachments-2026-12-13.tar.gz -C /app/library-server/storage
createdb library_server
pg_restore --no-owner --dbname="$DATABASE_URL" library-2026-12-13.dump
```

`SECRET_KEY_BASE` is part of the state too: sessions and upload links are signed with it, and a server restored with another one signs everybody out. Keep it with the backups, apart from them: the variable, or, where the server made its own, `storage/secret_key_base` on the storage volume. A library's own export (its settings page, "Export library ZIP") is not a backup of the server: it holds each file's current version and its mirrors' records, not the history, the people or the tokens.

## Attachment storage

An attachment's bytes are kept by a storage adapter (`engines/factorin_library/lib/factorin_library/storage.rb`), chosen by the environment:

| Variable | |
|---|---|
| `FACTORIN_STORAGE` | `disk` (the default) or `s3` |
| `FACTORIN_STORAGE_ROOT` | disk: the directory, `storage/attachments` by default. It must persist across restarts and deploys |
| `FACTORIN_DISK_TRANSFER_URL` | disk: the absolute URL of this server's `/storage`, where it serves upload and download URLs. `https://$LIBRARY_SERVER_HOST/storage` by default, and none without `LIBRARY_SERVER_HOST` |
| `FACTORIN_S3_BUCKET` | s3: the bucket, required |
| `FACTORIN_S3_REGION` | s3: its region, `us-east-1` by default |
| `FACTORIN_S3_ENDPOINT` | s3: the URL of any S3-compatible store that is not AWS (R2, MinIO, Backblaze) |
| `FACTORIN_S3_FORCE_PATH_STYLE` | s3: `true` for a store that addresses a bucket by path, as MinIO does |

An S3 store's credentials come from the standard AWS environment (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, a profile or an instance role). The S3 adapter needs the `aws-sdk-s3` gem, which is this host's optional `s3` bundle group: `bundle config set --local with s3`. A server on disk bundles none of it, and the S3 adapter names the gem if it is missing.

A disk writes each file atomically. Where `FACTORIN_DISK_TRANSFER_URL` is set it hands out time-limited upload and download URLs as an S3 store does, signed with this server's secret and served by `StorageTransfersController` (`PUT` and `GET /storage/:token`): each names one key and one direction, a body over the attachment limit is refused, and a download is sent with `nosniff` and a sandboxing `Content-Security-Policy`, since it comes from this server's own origin rather than a bucket's. The proxy in front of the server must allow a request body as large as the attachment limit. Without the URL a disk mints none, and a file over the inline limit can be neither written nor read through MCP. Upload tickets never redeemed are pruned from the disk as later ones are handed out, at most once an hour. On S3 the server lists and deletes nothing, so the bucket needs a lifecycle rule to expire them: `config/s3-lifecycle.json` expires `attachment-uploads/` after a day and aborts multipart uploads a crash left incomplete after a week. Apply it once, when the bucket is made:

```bash
aws s3api put-bucket-lifecycle-configuration --bucket <bucket> \
  --lifecycle-configuration file://library-server/config/s3-lifecycle.json
```

Without it, every abandoned upload stays in the bucket, at whatever size was PUT: an upload URL does not bind the declared size. Every other key starts `libraries/{library_id}/`, so one library's files sit under one prefix in either store.

The library's size limits are read the same way, each with its default: `FACTORIN_ATTACHMENT_MAX_BYTES` (500 MB), `FACTORIN_VERSION_MAX_BYTES` (10 MB), `FACTORIN_ATTACHMENT_INLINE_BYTES` (8 KB, text at or under it kept in the version rather than in storage), `FACTORIN_MCP_INLINE_BYTES` (8 MB), `FACTORIN_PREVIEW_MAX_BYTES` (10 MB), `FACTORIN_TEXT_DIFF_MAX_BYTES` (1 MB) and `FACTORIN_FOLDER_UPLOAD_MAX_BYTES` (2 GB, every file of one folder upload together).

The suite keeps its attachments under `tmp/storage/attachments`. CI runs it twice: on disk in the `library-server` job, and in the `library-server-s3` job on the S3 test store (`bin/s3-test-store`), with the `s3` group and `FACTORIN_STORAGE=s3`. The adapter's own S3 tests, and the contract's S3 attachment test, run wherever `FACTORIN_TEST_S3_ENDPOINT` names a store, and skip where it does not.

## Sending email

Without email, the server still works: an invitation's link is copied from People and sent by hand, and a password is reset from the command line. To have it send invitations and password resets itself, give it an email provider's SMTP settings:

1. Sign up with a provider that offers SMTP, such as Postmark, Resend, Mailgun or Amazon SES, and verify the domain you will send from.
2. Copy its SMTP host, port, username and password.
3. Set them as `SMTP_ADDRESS`, `SMTP_PORT`, `SMTP_USERNAME` and `SMTP_PASSWORD`, and set `FACTORIN_MAIL_FROM` to an address on that domain, such as `Library <library@example.com>`: in `.env` beside `compose.yml`, or in the server's environment however you run it.
4. Restart the server (`docker compose up -d`).

Invitations are then emailed, People offers Resend, and "Forgot password" on the sign-in page emails a reset link.

## Mirroring private repositories

A mirror of a public repository needs nothing. To mirror a private one, give the server a GitHub token that can read it:

1. On GitHub, open **Settings → Developer settings → Personal access tokens → Fine-grained tokens** and choose **Generate new token**.
2. Under **Repository access**, choose the repositories to mirror (or all of them), and under **Permissions**, give **Contents** read-only access. Nothing else is needed.
3. Set the token as `GH_TOKEN`: in `.env` beside `compose.yml`, or in the server's environment however you run it.
4. Restart the server (`docker compose up -d`).

The new mirror form then says the server clones with its own token, and a private repository that token reads mirrors like a public one. The token is read only to clone and sync; a mirror stays read-only here.

## Syncing mirrors on a schedule

A mirror whose owner asked for it to be kept in sync (`git_sources.auto_sync`) is pulled by `SyncMirrorsJob`, which fans out one `SyncFolderJob` per mirror. Both jobs are the engine's, and each host schedules `SyncMirrorsJob` itself: this one in `config/recurring.yml`, every night at 04:00, on Solid Queue.

A server that runs no Solid Queue (`SOLID_QUEUE_IN_PUMA=false` and no `bin/jobs`) schedules the engine's rake task instead, which syncs the same mirrors one at a time in its own process, running whatever a sync enqueues (each new version's diff) inline:

```bash
# crontab: every night at 04:00
0 4 * * * cd /srv/factorin-library-server/library-server && RAILS_ENV=production bin/rails mirrors:sync
```

A mirror that fails is reported on stderr and the rest still sync; the task exits non-zero if any failed, and the next run tries it again. After each sync the task also diffs any version under the mirror still without a diff, so a diff that failed once is redone on the next run even when the repository has not moved since. A systemd timer works the same way.

## Command line

Everything the first-run and Access tokens pages do, an administrator can also do from the command line, in a container through `docker compose exec web` (or `docker exec -it library`):

```bash
bin/rails "library_server:library[Notes,me@example.com]"     # a library, and its admin's login if it has none
bin/rails "library_server:password[me@example.com]"          # set a password, asked for without echo
bin/rails "library_server:token[me@example.com]"             # a token, read and write, for a year, printed once
bin/rails "library_server:token[me@example.com,content:read,30]"
bin/rails "library_server:tokens[me@example.com]"            # each token's id, grants, expiry and state
bin/rails "library_server:revoke[<id>]"
```

A login made by `library_server:library` has no password anyone knows until one is set with `library_server:password` or reset from the sign-in page.

## FactorIn Cloud

This server mentions the hosted edition, FactorIn Cloud, where somebody meets something it does and this server does not, and only there. Every mention is `CloudAds` (`app/models/cloud_ads.rb`), its words this server's locale (`config/locales/en.yml`, `cloud_ads`), and each links to the pricing page:

- the note form: under its drop zone, FactorIn Cloud imports a Word document or a PDF as a note;
- any upload that stores a Word document or a PDF as an attachment, through the note, prompt or attachment form or a folder's upload: a toast says FactorIn Cloud imports one as a note;
- above a mirror's name: a mirror is read-only here, and FactorIn Cloud saves a change made to it to its repository;
- above a prompt's name: on the Agents plan of FactorIn Cloud an agent runs it in the background;
- above a skill's name: on FactorIn Cloud an agent following it reaches the APIs and accounts it requires;
- Access tokens: ChatGPT connects by signing in rather than with a token, and on FactorIn Cloud every AI app does;
- People, for an admin: on FactorIn Cloud they see what their team's agents read and write;
- a new mirror's form, with no `GH_TOKEN`: on FactorIn Cloud a connected GitHub account mirrors private repositories;
- the invite form, with no `SMTP_ADDRESS`: add an email provider, or FactorIn Cloud emails every invitation;
- a library's settings: its export imports into FactorIn Cloud;
- Server: FactorIn Cloud runs the library for you, with nothing to look after.

The ads on a page are one component, `CloudAdComponent`, which each page draws through the engine's load hooks and named calls (`config/initializers/cloud_ads.rb`). Set `HIDE_FACTORIN_CLOUD_ADS` to anything truthy (`true`, `1`) to silence every one.

**Moving a library to FactorIn Cloud.** A library's admin exports it from its settings page ("Export library ZIP") and imports the ZIP in the new library's settings there ("Import a library", `LibraryImporter`, the engine's, so either host imports from either). Every file lands at its path, prompts as prompts. A mirror is not copied: the export records each mirror's repository, ref and path in the repository (`.factorin-library.json` beside the files), and the import adds the mirror again from that record and syncs it, so the repository stays the truth. History, people and tokens do not travel.

## Development

```bash
cd library-server
bin/setup          # installs the gems, prepares the database and builds the stylesheet
bin/rails server   # http://localhost:3000, which opens on the first-run page
```

The tests need PostgreSQL, and run offline:

```bash
bin/rails test               # the server's tests and every test of the library core
bin/rails test test/system   # the browser test, in headless Chrome
```

[ARCHITECTURE.md](ARCHITECTURE.md) explains how the server and the library core fit together.

## Source

The server is free software under the AGPL, which asks a server to offer its source to everybody who uses it over a network. Every page links to it ("Source", in the header), and its MCP server reports it as its `websiteUrl` and says it in its connection instructions: `FactorinLibrary.source_link`, the public repository (`FACTORIN_SOURCE_URL`, `https://github.com/FactorInAI/factorin-library-server` by default) at the commit running (`FACTORIN_SOURCE_REVISION`, which the image's build sets from `--build-arg SOURCE_REVISION=…`; without it the link is the repository). A fork sets `FACTORIN_SOURCE_URL` to its own.

## License

The repository's README, "License", and its `LICENSE`, `NOTICE` and `TRADEMARKS.md`, which this directory carries too. Contributions are accepted under the contributor license agreement, `CLA.md` at the repository's root.
