# FactorIn library server

A library your agents read and write: notes, prompts, skills and files in folders, with every version kept, served over MCP to Claude, Codex, Cursor and any other AI app that connects with a token, and in the browser to the people you invite. This is the server you run yourself: a Rails app with PostgreSQL and nothing else.

[![Watch the FactorIn library server demo](docs/demo-video.png)](https://www.tella.com/video/factor-in-library-server-demo-1oftfqre)

[FactorIn Cloud](https://factor.in) runs the same library for you, and adds:

- **Hosting done for you:** high availability, redundancy, a private network behind a firewall, and every update applied for you.
- **Sign-in for every AI app:** ChatGPT, Claude and the rest connect to your library by signing in, with no token to copy.
- **Writable GitHub mirrors:** a change made to a mirror from any app is saved to its repository.
- **Integrations and tool registry:** reach third-party APIs and accounts from one tool registry and credential store, running on your own keys or ours (via credits).
- **Background runs:** on the Agents plan, an agent runs a prompt on its own, with no AI app open, and saves what it makes to your library.
- **Your team's usage:** which notes, prompts and skills your team's agents read and write, by whom, and through which AI app.
- **Word documents and PDFs as notes:** imported, OCR'd and stored with their images, so they read in the editor and turn up in search.

To move a library there, export it from its settings and import the ZIP: every file comes along, and each mirror is added again from GitHub. See [pricing](https://factor.in/pricing/).

## Quick start

With Docker, from this directory:

```bash
docker compose up
```

Open **http://localhost:3000** and create the first account, which is the server's admin. Then connect an AI app from **Access tokens** in the account menu.

This serves plain HTTP on your own machine. **[library-server/README.md](library-server/README.md)** covers everything else: requirements, every setting, running it for others behind TLS, upgrading, backup and restore, and building from source.

## What is here

- `library-server/` is the server: a Rails 8 app with its own sign-in and database.
- `engines/factorin_library/` is the library core the server runs: the library, its content and versions, access, GitHub mirrors, search, the MCP tools and the library's pages. FactorIn Cloud runs the same core. [library-server/ARCHITECTURE.md](library-server/ARCHITECTURE.md) explains how they fit together.

## Contributing

Pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) first: every contribution is accepted under the contributor license agreement. To report a vulnerability, see [SECURITY.md](SECURITY.md).

## License

The library server and the library core are free software under the GNU Affero General Public License, version 3 only ([LICENSE](LICENSE), and `NOTICE` in each directory). If you run a modified version on a server that people reach over a network, the license requires you to offer them its source; every page and the MCP server link to it already.

The FactorIn name, logotype and mark are not part of that license: [library-server/TRADEMARKS.md](library-server/TRADEMARKS.md) says how they may be used. Contributions are accepted under the contributor license agreement in [CLA.md](CLA.md).
