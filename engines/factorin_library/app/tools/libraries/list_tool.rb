# frozen_string_literal: true

module Libraries
  # The shelf: every library this person can reach, with the slug a tool call
  # names it by and whether it can be written.
  #
  # A client is told the same list in the `initialize` instructions, so in the
  # ordinary case this is never called. It exists for a connection whose
  # instructions have gone stale — somebody was added to a team after the
  # client connected — and for a client that ignores instructions. A refresh,
  # not a required first step.
  class ListTool < FactorinLibrary.parent_tool
    namespaced_tool_name "list_libraries"
    required_scope "content:read"
    title "List #{FactorinLibrary::Brand::NAME} libraries"
    description "List every #{FactorinLibrary::Brand::NAME} library the user can reach, with the slug to pass as `library` to other tools and whether each can be written. Call it when a tool refuses for want of a library, or when the list given at connection time may be out of date."
    annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(properties: {}, required: [])

    def self.call(server_context:)
      authorize_read!(server_context)
      recover(server_context) do
        lines = server_context.reachable.lines
        text(lines.empty? ? "No library is reachable." : lines.join("\n"))
      end
    end
  end
end
