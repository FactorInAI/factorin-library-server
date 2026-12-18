ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)

# Rails prefers DATABASE_URL to database.yml, and a shell may have one set for
# another app. Outside production this host reads database.yml alone, so it
# can never migrate, purge or test against another app's database.
ENV.delete("DATABASE_URL") unless ENV["RAILS_ENV"] == "production"

# `bin/rails test` runs the library engine's tests with this host's own:
# every engine test runs here, against this host's database and identity.
ENV["DEFAULT_TEST"] ||= "{test,../engines/factorin_library/test}/**/*_test.rb"

require "bundler/setup"
