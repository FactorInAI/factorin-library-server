# FactorIn library server

A library your agents read and write: notes, prompts, skills and files in folders, with every version kept, served over MCP to Claude, Codex, Cursor and any other AI app that connects with a token, and in the browser to the people you invite. This is the server you run yourself: a Rails app with PostgreSQL and nothing else.

FactorIn Cloud runs the same library for you, with integrations and background runs on top: [factorin.com](https://factorin.com).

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
