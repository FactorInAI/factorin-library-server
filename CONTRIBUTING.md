# Contributing

Thank you for helping. A few things to know before you open a pull request.

## The contributor license agreement

Every contribution is accepted under the [contributor license agreement](CLA.md). When you open your first pull request, a bot asks you to agree to it once, by comment. If your employer or a client owns what you contribute, it also asks you to confirm that you are authorized to agree for it. Nothing is merged until the agreement is signed.

## How a pull request lands

The code in `engines/factorin_library/` and `library-server/` is published from the repository FactorIn Cloud is built from, so a pull request that changes it is not merged here. Once it is reviewed and approved, we bring it into that repository, and it comes back here in a later commit with you as its author. Your pull request is then closed with a link to that commit.

A pull request that changes only this repository's own files (this guide, the README, the compose file, the workflows) is merged here as usual.

## Running the tests

You need Ruby (the version in `.ruby-version`) and PostgreSQL 13 or later.

```bash
cd library-server
bin/setup --skip-server
bin/rails test               # the server's tests and the library core's
bin/rails test test/system   # the browser test, in headless Chrome
```

The library core's tests live in `engines/factorin_library/test` and run with the server's. The [server's README](library-server/README.md) says more about each.

## The name

The license covers the code, not the FactorIn name, logotype or mark. A fork you distribute or run for others needs a name of its own: see [library-server/TRADEMARKS.md](library-server/TRADEMARKS.md).
