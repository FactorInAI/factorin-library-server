# frozen_string_literal: true

# What one person may do with one thing in a library, defined once.
#
# There are two answers and a refusal, and nothing else:
#
#   :editable   a member whose role on the record reaches write, outside a
#               mirror, in a library open to writes — read and write.
#   :read_only  a member whose role on the record only reads, or one looking
#               at a GitHub-mirrored folder (one the host does not write
#               back, Folder#read_only?) or at a library the host has
#               closed to writes (Library#read_only?). The web UI badges it;
#               every other surface refuses the write.
#   :none       everybody else: somebody who is not a member, and a member
#               whose role on the record reaches nothing. There is no public
#               content: a row is reachable through a membership, or it is not
#               reachable.
#
# ReachableLibraries answers "which libraries"; this answers "what, inside
# one". The web, MCP and any surface a host adds all ask here, so a rule
# changed in this file is changed on every surface at once — which is the point of it. No
# surface keeps an idea of membership or visibility of its own to disagree
# with this one.
#
# The role asked is the member's effective role on the record (EffectiveRole):
# their library role, raised by every LibraryGrant on the record's folder or a
# folder above it. It caps everything on the read < write < destructive scale.
# Each action is classified once, in ACTION_EFFECTS, and #allows? lets an
# action through when the level permits it and its effect is within the
# role's ceiling. A Viewer reads :read_only; an Editor edits but does not
# archive or delete; a Member and an Admin do all of it. A host adds actions of
# its own through the :content_access load hook (#action_effects).
# A custom member has a library role that reaches nothing, so they reach what
# their grants name and nothing else.
#
# Version history goes with reading: whoever reads a record reads how it got
# there (#histories?).
#
# A plain domain object beside ReachableLibraries and MirrorReadOnly: it answers
# questions and changes nothing.
class ContentAccess
  LEVELS = %i[none read_only editable].freeze

  # Every core content action on the effect scale, once.
  ACTION_EFFECTS = {
    view: "read", search: "read", history: "read",
    create: "write", edit: "write", move: "write", rename: "write", convert: "write", annotate: "write", roll_back: "write",
    # A folder put back to a point in time archives what was created since.
    archive: "destructive", delete: "destructive", restore: "destructive"
  }.freeze

  # Every action this host classifies: the core's, and whatever the host adds
  # by prepending to this through the :content_access load hook.
  def self.action_effects = ACTION_EFFECTS

  # The effect of one action. Raises KeyError for an action nothing classifies.
  def self.effect_of(action) = action_effects.fetch(action.to_sym)

  # The actions that change a folder itself rather than what is in it: its
  # name, its place, whether it is there at all. Each is a change to the
  # folder that holds it, so it is asked of the role there
  # (EffectiveRole#for_action): a grant on a folder reaches everything in it,
  # and the folder's own row stays its parent's. An item needs no such rule,
  # because its role already is its folder's.
  ON_ITSELF = %i[move rename archive delete].freeze

  def self.for(user, record) = new(user, record)

  # A resolver searches a library, but its caller may reach only one subtree.
  # Authorize the result before any surface serializes its contents.
  def self.link_viewable?(user, result)
    return false unless result

    record = linked_record(result)
    record.present? && self.for(user, record).viewable?
  end

  # The record a resolver result names. A host whose resolver finds more kinds
  # of record adds them by prepending to this.
  def self.linked_record(result) = result[:content_item] || result[:folder] || result[:skill]

  def initialize(user, record)
    @user = user
    @record = record
  end

  attr_reader :user, :record

  def level
    @level ||= if !role&.permits?(:view)
      :none
    elsif library.read_only? || mirrored? || !role.permits?(:edit)
      :read_only
    else
      :editable
    end
  end

  def viewable? = level != :none

  def editable? = level == :editable

  def read_only? = level == :read_only

  # Whether this person may take the action (a key of .action_effects) on the
  # record: a read needs the record viewable, anything else editable, and every
  # action's effect within the member's role for it, which for an action on a
  # folder itself (ON_ITSELF) is the role on the folder holding it.
  def allows?(action)
    effect = self.class.effect_of(action)
    return viewable? if effect == "read"
    editable? && role_permits?(action)
  end

  # Archive and delete: destructive, so a Member's and not an Editor's.
  def archivable? = allows?(:archive)

  # The role's half of #allows? alone: whether the member's role for the
  # action (EffectiveRole#for_action) reaches its effect. For a surface whose
  # service already refuses a mirror or a closed library with its own message.
  def role_permits?(action) = !!effective.for_action(node, action)&.permits?(action)

  # The member's effective role on the record, nil for anyone who is not a
  # member of its library.
  def role
    return @role if defined?(@role)
    @role = effective.on(node)
  end

  # The member's role in the library as a whole, whatever the record.
  def library_role = effective.library_role

  # Whether this person may create something directly inside the record. The
  # same as #editable? everywhere but one place: a mirror's own root is the
  # person's to rename, move or archive, but what lands in it is the
  # repository's (Folder#contents_read_only?), so nothing is made there.
  def accepts_children? = editable? && !contents_read_only?

  def member? = effective.member?

  # Whether the member's library role reaches the whole library, rather than
  # the folders their grants name.
  def whole? = effective.whole?

  # Whether this person may change local metadata about the record: a skill's
  # integration requirements. They are not the repository's, so a mirror
  # does not close them the way it closes the bytes — a member may
  # annotate a mirrored skill at any depth, and the nesting is not the
  # question. A closed library and a role that does not write still are.
  def annotatable? = !library.read_only? && role_permits?(:annotate)

  # Version history: whoever reads the record reads how it got there.
  def histories? = viewable?

  private

  def effective = @effective ||= EffectiveRole.for(user, library)

  # MirrorReadOnly, as a level: nothing under a mirror is written locally,
  # unless the host writes its changes to the repository (Folder#read_only?).
  def mirrored? = node.respond_to?(:local_edits_forbidden?) && node.read_only?

  def contents_read_only? = node.respond_to?(:contents_read_only?) && node.contents_read_only?

  # The row under a facade: a Prompt or Note wraps a ContentItem, a Skill wraps
  # a Folder. Anything else — a host's own record — is its own node.
  def node
    @node ||= if record.is_a?(ContentItemFacade)
      record.content_item
    elsif record.is_a?(Skill)
      record.folder
    else
      record
    end
  end

  # Every record answers for its own library, so this names no class a host
  # may not have.
  def library
    @library ||= record.library if record.respond_to?(:library)
  end

  ActiveSupport.run_load_hooks(:content_access, self)
end
