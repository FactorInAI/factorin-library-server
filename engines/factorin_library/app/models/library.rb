# A library: the place. It owns folders, content items, memberships and the
# grants they hold on its folders, and nothing about who pays for it.
#
# This is the one implementation, shared by every host. The core never names
# who pays: a host that bills keeps that on columns of its own.
#
# A host adds to it through the :library load hook, which runs at the end of
# this class body and again on every reload. A host may close a library to writes (#read_only?);
# nothing a host adds can open one, because every decision about who may do
# what is ContentAccess's and ReachableLibraries', which read memberships,
# grants and this one predicate.
class Library < ApplicationRecord
  self.implicit_order_column = "created_at"

  # Slugs no library may take: the first segments the library's own pages
  # (its people and settings under /libraries, an invitation's under
  # /invitations), MCP endpoint, disk transfers (StorageTransfersController) and Turbo's
  # history routes answer, and names that would read as the service's own
  # (www, official, staging). A host adds every first segment it serves besides
  # (FactorinLibrary.config.reserved_slugs); Library.reserved_slugs is the two
  # together, and the only list anything should ask.
  #
  # The list is also what keeps /:slug/*path — the glob every library node is
  # addressed through — from swallowing the rest of the site: the router only
  # enters the library scope for a slug that is not reserved. So every first
  # segment a request can reach on the app host has to be named, here or by
  # the host, or a request for it is read as somebody's library.
  #
  # Being drawn before the glob is not protection. A route wins only the verbs
  # it claims and falls through on the ones it does not, so a route set that
  # stops claiming a verb turns that verb into a library lookup. Nor is being
  # drawn last unusual: the framework appends its own routes after every route
  # a host draws, and so does an engine mounted at the root. A webhook route
  # missing from the list reads every delivery as a library and redirects it
  # to sign-in.
  #
  # A segment no library could be slugged anyway (SLUG_FORMAT, SLUG_LENGTH:
  # /up, /.well-known) needs no entry.
  CORE_RESERVED_SLUGS = %w[
    new edit delete update download settings
    library libraries note notes prompt prompts skill skills tag tags
    asset assets www www1 www2 www3 mail ftp
    official public private test staging demo example examples
    open closed completed pending archived
    health status mcp storage rails invitations
    recede_historical_location resume_historical_location
    refresh_historical_location
  ].freeze

  def self.reserved_slugs = CORE_RESERVED_SLUGS + FactorinLibrary.config.reserved_slugs

  # Canonical slug shape (GitHub username rules) and length bounds. Single source
  # of truth — the model validation, the team-setup form, and the library
  # settings form all validate against these, so advisory client-side checks and the
  # authoritative server check never drift. See feedback: single-source-defaults.
  SLUG_FORMAT = /\A[a-z0-9](?:[a-z0-9]|[-_](?=[a-z0-9]))*\z/i
  SLUG_LENGTH = (3..39)

  # What a host may say about a library and nothing more: whether it is closed
  # to writes. A module rather than a method on the class so a host's own
  # #read_only? sits above it.
  module HostRestrictions
    def read_only? = false
  end
  include HostRestrictions

  # ── Membership ───────────────────────────────────────────────────────

  has_many :library_memberships, dependent: :destroy
  has_many :users, through: :library_memberships
  has_many :admins, -> { merge(LibraryMembership.admin) }, through: :library_memberships, source: :user

  # Alphabetical. A host may order its own way by redefining this scope in its
  # :library hook.
  scope :sorted, -> { order(name: :asc) }

  validates :name, presence: true

  # Whoever creates a library is its first member, and an admin. A host may
  # write more memberships as the library is created.
  attr_accessor :creator

  before_create do
    library_memberships.new(user: creator, role: "admin") if creator.present?
  end

  # ── Content ──────────────────────────────────────────────────────────────

  has_many :content_items, dependent: :destroy
  has_many :folders, dependent: :destroy
  has_many :library_grants, dependent: :destroy
  has_many :prompts, -> { where(kind: "prompt") }, class_name: "ContentItem"
  # A skill is a Folder with kind "skill".
  has_many :skills, -> { skills }, class_name: "Folder"

  # ── Slugs ────────────────────────────────────────────────────────────────

  # The slugs it was at before, each sending its pages here.
  has_many :slug_redirects, class_name: "LibrarySlugRedirect", dependent: :delete_all
  after_update :keep_former_slug, if: :saved_change_to_slug?

  # Callers that must force a user-chosen slug (e.g. signup) set this so a blank
  # slug fails presence/length validation instead of being auto-derived.
  attr_accessor :require_explicit_slug

  # Auto-generate slug from name if not provided — unless the caller demands an
  # explicit one.
  before_validation :generate_slug, if: -> { slug.blank? && name.present? && !require_explicit_slug }

  # Slug validations (GitHub username rules)
  validates :slug, presence: true,
    uniqueness: {case_sensitive: false},
    length: {minimum: SLUG_LENGTH.min, maximum: SLUG_LENGTH.max},
    format: {
      with: SLUG_FORMAT,
      message: "may only contain alphanumeric characters, hyphens, or underscores, and cannot begin or end with a hyphen/underscore or have consecutive special characters"
    }
  # Reserved without regard to case, as the router matches it: "SETTINGS" is
  # as unreachable as "settings".
  validate { errors.add(:slug, "is reserved") if slug.present? && self.class.reserved_slugs.include?(slug.downcase) }
  # A former slug stays its library's while it redirects there.
  validate { errors.add(:slug, :taken) if slug.present? && LibrarySlugRedirect.where.not(library_id: id).by_normalized_slug(slug).exists? }

  # Case-insensitive slug lookups — slugs preserve the case they are given
  # but are unique without regard to case (like GitHub usernames). The one
  # place the normalization rule is written; every lookup goes through it.
  scope :by_normalized_slug, ->(slug) { where("lower(libraries.slug) = ?", slug.to_s.strip.downcase) }

  def self.find_by_slug(slug)
    by_normalized_slug(slug).first
  end

  def self.find_by_slug!(slug)
    by_normalized_slug(slug).first!
  end

  # Validate a slug's SHAPE only (format, length, reserved) without checking
  # uniqueness. Used by the team-setup form, where uniqueness is deliberately
  # deferred to provision time (allocate_slug increments on collision). Returns
  # an array of human-readable errors — empty when the shape is acceptable.
  def self.slug_shape_errors(slug)
    slug = slug.to_s
    errors = []
    errors << "can't be blank" and return errors if slug.blank?
    errors << "is too short (minimum is #{SLUG_LENGTH.min} characters)" if slug.length < SLUG_LENGTH.min
    errors << "is too long (maximum is #{SLUG_LENGTH.max} characters)" if slug.length > SLUG_LENGTH.max
    errors << "may only contain letters, numbers, hyphens, or underscores" unless slug.match?(SLUG_FORMAT)
    errors << "is reserved" if reserved_slugs.include?(slug.downcase)
    errors
  end

  # Allocate a unique, valid slug starting from +desired+.
  # Sanitizes input (preserving case), then appends 2, 3, … until the slug
  # is neither taken (case-insensitively) nor reserved. Pass +excluding:+ to
  # skip a specific library id (needed when re-slugging an existing library).
  def self.allocate_slug(desired, excluding: nil)
    base = desired.to_s
      .gsub(/[^a-z0-9-]/i, "-")
      .gsub(/-+/, "-")
      .gsub(/\A-|-\z/, "")
      .first(39)
    base = "library-#{SecureRandom.hex(4)}" if base.blank? || base.length < SLUG_LENGTH.min

    scope = excluding.present? ? where.not(id: excluding) : all
    candidate = base
    counter = 2
    former = excluding.present? ? LibrarySlugRedirect.where.not(library_id: excluding) : LibrarySlugRedirect.all
    until !scope.by_normalized_slug(candidate).exists? && !former.by_normalized_slug(candidate).exists? &&
        !reserved_slugs.include?(candidate.downcase)
      candidate = "#{base.first(35)}#{counter}"
      counter += 1
    end
    candidate
  end

  # Host additions: see the class comment. Last, so a host's callbacks and
  # predicates sit above the ones declared here.
  ActiveSupport.run_load_hooks(:library, self)

  private

  def generate_slug
    self.slug = self.class.allocate_slug(name, excluding: id)
  end

  # The slug it leaves redirects here, and the one it takes back, if it was
  # one of its own, no longer needs to.
  def keep_former_slug
    former = slug_before_last_save
    slug_redirects.by_normalized_slug(slug).delete_all
    slug_redirects.create!(slug: former) if former.present? && !former.casecmp?(slug) && !slug_redirects.by_normalized_slug(former).exists?
  end
end
