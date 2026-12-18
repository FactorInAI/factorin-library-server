# frozen_string_literal: true

# The one place a write asks the actor's role. Every service that changes a
# library calls it with the action it really performs
# (ContentAccess.effect_of), which is not always the name of the request
# that reached it: a move into an archive is an archive, an import over an
# existing file is an edit. So the decision sits beside the effect, once, and
# every surface (the web, MCP, any a host adds) is held to it whether or not
# it gated the request itself.
#
# The role asked is the actor's effective role on the record written
# (EffectiveRole): their library role, raised by any grant on the record's
# folder or one above it. So every write service passes the folder or item it
# writes, and a new folder or item is asked of the folder it is made in. A
# write that passes no record (one at the library root, or one a host makes
# outside the folders) is asked of the library role alone.
#
# The actor is required and has no default, so a forgotten one is an
# ArgumentError rather than a write nobody was asked about. `actor: nil` is
# the system's own write (a sync, a seed, a job acting for nobody) and
# passes. A person with no membership has no role and is refused.
#
# Refused is a SecurityError rather than a StandardError, so the blanket
# `rescue => e` a controller keeps for service failures cannot turn a refusal
# into a flash and carry on. Each surface answers it once, in its own terms: a
# 404 on the web, an error the model reads over MCP.
#
# A plain domain object beside LibraryRole: it decides and changes nothing.
module RoleGuard
  class Refused < SecurityError; end

  module_function

  # Raises unless the actor's role on `record`, in `library`, reaches `action`.
  def authorize!(library, action, actor:, record: nil)
    return unless actor && library

    role = EffectiveRole.for(actor, library).for_action(record, action)
    raise Refused, "#{library.name} (library: #{library.slug}) has no membership for this user" if role.nil?
    return if role.permits?(action)

    verb = (ContentAccess.effect_of(action) == "destructive") ? "archive, delete or publish" : "change content"
    where = record.respond_to?(:path) ? " in #{record.path}" : ""
    raise Refused, "#{library.name} (library: #{library.slug}) gives this user the #{role} role#{where}, which can't #{verb}"
  end

  # Whether .authorize! would let it through, for a write that is one of
  # several a change makes and is left out rather than refusing the change
  # (LinkRewriter, RequirementPathRewriter).
  def permits?(library, action, actor:, record: nil)
    authorize!(library, action, actor: actor, record: record)
    true
  rescue Refused
    false
  end
end
