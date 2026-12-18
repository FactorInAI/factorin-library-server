require_relative "lib/factorin_library/version"

# The FactorIn library core: the library, its members, folders, content and
# versions, the access seams and mirrors. A host loads it by path, as the
# library server (library-server/) does. It declares only what its own files
# need, so a host that depends on it gains no gem it does not use.
Gem::Specification.new do |spec|
  spec.name = "factorin_library"
  spec.version = FactorinLibrary::VERSION
  spec.authors = ["FactorIn"]
  spec.summary = "The FactorIn library core, which the library server runs."
  spec.license = "AGPL-3.0-only"

  spec.files = Dir["{app,config,db,lib,public,vendor}/**/*", "factorin_library.gemspec", "LICENSE", "NOTICE"]
  spec.require_paths = ["lib"]

  # An invitation's email (LibraryInvitationMailer). The engine requires it
  # itself.
  spec.add_dependency "actionmailer", ">= 8.1"
  spec.add_dependency "activejob", ">= 8.1"
  spec.add_dependency "activerecord", ">= 8.1"
  # A note's and a prompt's markdown, rendered on their pages
  # (MarkdownHelper). The engine requires it itself.
  spec.add_dependency "commonmarker", "~> 3.0"
  # A CSV attachment's table on its page (Files::ViewerComponent): no longer a
  # default gem since Ruby 3.4.
  spec.add_dependency "csv", "~> 3.3"
  # An attachment's content type, from its name when the writer gives none.
  spec.add_dependency "marcel", "~> 1.0"
  # The MCP endpoint and its tools (Mcp::Serving, FactorinLibrary::Tool). A
  # range, not a pin: each host's Gemfile pins the exact version, so a bump
  # there (Dependabot's included) cannot contradict the engine.
  spec.add_dependency "mcp", "~> 1.11"
  spec.add_dependency "railties", ">= 8.1"
  # The web layer: its pages are navigated by frame and stream (Turbo), its
  # behaviors are Stimulus controllers served by import map, and its pages and
  # primitives are components. The engine requires each itself
  # (lib/factorin_library.rb), since Bundler requires only what a Gemfile
  # names. Ranges, not pins, as for mcp above.
  spec.add_dependency "importmap-rails", "~> 2.2"
  spec.add_dependency "stimulus-rails", "~> 1.3"
  spec.add_dependency "turbo-rails", "~> 2.0"
  spec.add_dependency "view_component", "~> 4.24"
  # The exporters write a ZIP and an upload may arrive as one. Each requires
  # "zip" where it is used.
  spec.add_dependency "rubyzip", "~> 3.2"
end
