# frozen_string_literal: true

# A membership's rung on the ladder, and the ceiling it puts on the effect
# scale every action is classified on:
#
#   read         changes nothing anyone sees
#   write        changes the library's own data, and can be undone
#   destructive  deletes, or sends or publishes beyond the library
#
#   custom  nothing
#   viewer  read
#   editor  write
#   member  destructive
#   admin   destructive, and manages the library
#
# Each role includes everything below it. Custom is the rung that reaches
# nothing library-wide: such a member reaches only the folders a LibraryGrant
# names, each at the role the grant carries (EffectiveRole). Nothing else
# compares role names: a check asks #permits? of a content action (ContentAccess.effect_of, the
# one place an action is classified) or #manages?. Anything
# off the scale — a role or an effect it does not know — is refused, never
# guessed.
#
# A plain domain object beside ContentAccess: it answers questions and changes
# nothing.
class LibraryRole
  # The effect scale, narrowest first: a ceiling allows an effect at or before
  # its own. Defined here, in the library core, so a host that classifies
  # actions of its own reads this scale rather than keeping another.
  EFFECTS = %w[read write destructive].freeze
  ROLES = %w[custom viewer editor member admin].freeze
  # The rung that reaches nothing on its own.
  CUSTOM = "custom"
  # The rung that manages the library.
  ADMIN = "admin"
  # What a grant on one folder may carry: every rung that reaches content.
  # Not custom, which reaches nothing, and not admin: what admin adds is
  # managing the library (#manages?), a question only the membership is
  # asked, so on a folder it would be a member under another name.
  GRANTABLE = %w[viewer editor member].freeze
  CEILINGS = {"custom" => "none", "viewer" => "read", "editor" => "write", "member" => "destructive", "admin" => "destructive"}.freeze
  DEFAULT = "member"

  # The role of a person in a library, nil when they are not a member.
  def self.for(user, library)
    return nil unless user && library
    name = LibraryMembership.where(user_id: user.id, library_id: library.id).pick(:role)
    name && new(name)
  end

  # The lower of two effects, either of which may be nil (no cap) or `none`.
  def self.min(*ceilings)
    scale = %w[none] + EFFECTS
    ceilings.compact.min_by { scale.index(it) || 0 }
  end

  def self.within?(effect, ceiling)
    effect_index = EFFECTS.index(effect.to_s)
    ceiling_index = EFFECTS.index(ceiling.to_s)
    !!(effect_index && ceiling_index && effect_index <= ceiling_index)
  end

  def initialize(name)
    raise ArgumentError, "unknown library role #{name.inspect}" unless ROLES.include?(name.to_s)
    @name = name.to_s
  end

  attr_reader :name

  def to_s = name

  def ceiling = CEILINGS.fetch(name)

  def allows?(effect) = self.class.within?(effect, ceiling)

  # The higher of two rungs, either of which may be nil.
  def self.max(*roles) = roles.compact.max_by { ROLES.index(it.name) }

  def custom? = name == CUSTOM

  # Whether the role reaches the whole library: every rung but custom, whose
  # reach is its grants and nothing else.
  def whole? = allows?("read")

  # Whether the role reaches a content action (ContentAccess.effect_of).
  def permits?(action) = allows?(ContentAccess.effect_of(action))

  # Members, folder grants, the library's settings, and whatever a host adds
  # that only an admin manages.
  def manages? = name == ADMIN

  def ==(other) = other.is_a?(LibraryRole) && other.name == name
  alias_method :eql?, :==

  def hash = name.hash

  ActiveSupport.run_load_hooks(:library_role, self)
end
