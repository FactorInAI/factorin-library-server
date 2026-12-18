# syntax=docker/dockerfile:1
# The library server's image, built from the repository's root so the engine
# its Gemfile names (../engines/factorin_library) is in the context:
#
#   docker build -f library-server/Dockerfile .
#
# Dockerfile.dockerignore beside this file keeps the context to the engine,
# this host and the Ruby version. config/deploy.yml builds and ships it with
# Kamal; any other container host runs it as it is, given DATABASE_URL and
# SECRET_KEY_BASE, with /app/library-server/storage on a volume.
#
# The image carries the license it is given under and every notice that
# comes with it: this server's LICENSE (AGPL-3.0), NOTICE and TRADEMARKS.md,
# the engine's LICENSE and NOTICE, and the license beside each vendored
# script, stylesheet, icon set and font (the build stops if one is missing).
#
# SOURCE_REVISION is the commit of the public repository it is built from,
# which every page and the MCP server link to (FACTORIN_SOURCE_REVISION,
# FactorinLibrary.source_link); without it they link to the repository.
#
#   docker build -f library-server/Dockerfile --build-arg SOURCE_REVISION=$(git rev-parse HEAD) .

ARG RUBY_VERSION=4.0.10
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

# git for a mirror's sync; libpq for Postgres; jemalloc for a smaller heap.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl git libjemalloc2 libpq5 postgresql-client && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# MALLOC_ARENA_MAX caps glibc's per-thread arenas for whatever jemalloc does
# not serve, which keeps a threaded server's memory from creeping.
ENV RAILS_ENV="production" \
    MALLOC_ARENA_MAX="2" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    BUNDLE_GEMFILE="/app/library-server/Gemfile"

WORKDIR /app/library-server

FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential libpq-dev libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# The gems first, so a change to the code alone reuses this layer.
COPY .ruby-version /app/.ruby-version
COPY engines/factorin_library/factorin_library.gemspec /app/engines/factorin_library/
COPY engines/factorin_library/lib/factorin_library/version.rb /app/engines/factorin_library/lib/factorin_library/
COPY library-server/Gemfile library-server/Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

COPY engines/factorin_library /app/engines/factorin_library
COPY library-server /app/library-server
RUN mkdir -p log tmp storage

# The license and the notices, wherever they sit in the tree: refused here
# rather than shipped without them.
RUN for file in \
      /app/library-server/LICENSE /app/library-server/NOTICE /app/library-server/TRADEMARKS.md \
      /app/engines/factorin_library/LICENSE /app/engines/factorin_library/NOTICE \
      /app/engines/factorin_library/vendor/phosphor/LICENSE; do \
      test -s "$file" || { echo "missing $file" >&2; exit 1; }; \
    done && \
    ls /app/engines/factorin_library/app/assets/fonts/*LICENSE* /app/engines/factorin_library/vendor/javascript/*.LICENSE >/dev/null

# The stylesheet (tailwindcss:build, which assets:precompile runs first) and
# the digested assets the engine's pages link to: the mark, the fonts and the
# scripts. Booting for it needs a secret, not the real one, and no database.
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

FROM base

# Where the image comes from and what it may be used under (OCI annotations).
ARG SOURCE_REVISION=""
LABEL org.opencontainers.image.title="FactorIn library server" \
      org.opencontainers.image.description="A self-hosted FactorIn library: notes, prompts, skills and files over the web and MCP" \
      org.opencontainers.image.source="https://github.com/FactorInAI/factorin-library-server" \
      org.opencontainers.image.licenses="AGPL-3.0-only" \
      org.opencontainers.image.revision="${SOURCE_REVISION}"
ENV FACTORIN_SOURCE_REVISION="${SOURCE_REVISION}"

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build --chown=rails:rails /app /app
USER 1000:1000

ENTRYPOINT ["/app/library-server/bin/docker-entrypoint"]
EXPOSE 3000
CMD ["./bin/rails", "server"]
