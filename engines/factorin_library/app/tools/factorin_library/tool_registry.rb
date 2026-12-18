# frozen_string_literal: true

# The library's MCP tools, and the tools a host registers beside them.
#
# Listed explicitly rather than via MCP::Tool.descendants so registration does
# not depend on autoload timing (test and development do not eager-load) and
# the surface area stays reviewable in one place.
#
# LIBRARY is what operates on the library itself, and the shelf of libraries
# a person can reach: what every host's endpoint serves. The reads come
# first, then the writes, and no tool mixes a read with a write, which the
# Claude directory refuses. Reads are safe, writes all go through a service,
# and archive is the only destructive-hinted one — and even it only hides
# rows; nothing here destroys content.
#
# The hints are what both directories review (Anthropic's review criteria,
# OpenAI's plugin guidelines): a title on every tool, and readOnlyHint,
# destructiveHint and openWorldHint as explicit booleans. destructiveHint
# follows the MCP spec's definition — an update that can lose data — and not
# "any write": factorin_write and factorin_write_attachment keep every earlier
# version, and factorin_move is reversed by moving back, so they are
# non-destructive writes a person can allow once. Archive is the one that
# takes a row out of the tree, so it is the one that always prompts.
#
# A host registers the tools it adds (.register) when it boots and again each
# time development reloads them, so .every names every tool any endpoint of
# that host can serve: what a naming test reads, and a request log looks a
# tool up in.
module FactorinLibrary::ToolRegistry
  LIBRARY = [
    # Read
    ::Libraries::ListTool,
    ::ContentItems::TreeTool,
    ::ContentItems::SearchTool,
    ::ContentItems::LinksTool,
    ::Skills::ListTool,
    ::ContentItems::ReadTool,
    ::ContentVersions::HistoryTool,
    # Write
    ::ContentItems::CreateTool,
    ::ContentVersions::CreateTool,
    ::Attachments::WriteTool,
    ::ContentItems::UpdateTool,
    ::ContentItems::ArchiveTool
  ].freeze

  class << self
    # Adds a host's tools to .every. Registering again replaces what was
    # registered under the same name, so a reload never leaves a stale class
    # behind.
    def register(name, tools)
      registered[name.to_sym] = Array(tools).freeze
    end

    def registered = @registered ||= {}

    # Every tool LIBRARY and the host's registrations name, once each.
    def every = (LIBRARY + registered.values.flatten).uniq

    # The tool `name` names among .every, or nil.
    def find(name) = every.find { it.tool_name == name }

    # The grants those tools need, in the order the host lists them
    # (FactorinLibrary.api_token_scopes): what an endpoint advertises and its
    # challenge asks for, so a connection is never asked for a grant none of
    # its tools needs.
    def scopes_for(tools)
      needed = tools.filter_map(&:required_scope)
      FactorinLibrary.api_token_scopes.select { needed.include?(it) }
    end
  end
end
