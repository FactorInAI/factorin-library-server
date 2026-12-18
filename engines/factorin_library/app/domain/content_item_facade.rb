class ContentItemFacade
  # A facade represents "this ContentItem interpreted as a kind.""

  # Expose underlying ContentItem for AR/ActionCable interfaces
  attr_reader :item

  # version: one of the item's versions to read it as, for a reader of its
  # history; the current one when none is named.
  def initialize(content_item, version: nil)
    raise ArgumentError, "Expected #{self.class.kind}, got #{content_item.kind}" unless content_item.kind == self.class.kind
    @item = content_item
    @version = version
  end

  # Semantic constructor to clarify intent
  def self.facade_from(content_item, version: nil)
    new(content_item, version: version)
  end

  def payload
    @payload ||= (@version || @item.current_version).payload
  end

  # Standard delegations
  delegate :id, :name, :path, :folder, :folder_id, :library, :library_id, :created_at, :updated_at,
    :effective_license, to: :item

  # ContentItem itself is the underlying record; expose it as `content_item` so
  # ContentAccess and other consumers don't have to special-case
  # facades.
  def content_item
    item
  end

  # Whether this file opens in a text editor rather than a viewer.
  #
  # True by default because every kind but one is markdown by definition. It is
  # load-bearing rather than cosmetic: a body field over bytes that are not text
  # posts a string on save, and whatever that string is, it is not the file.
  # Attachment overrides it — an attachment is text exactly when it is small
  # enough to be held inline, which is also the only case where the bytes are
  # known to survive a round trip through a JSON payload.
  #
  # Asked of the row rather than guessed from the extension. A guess that asks
  # whether the file previews as an image or a PDF hands a .zip or a .bin,
  # which previews as neither, a code editor over its own bytes.
  def editable_as_text? = true

  # An item has no license of its own: this is the one its folder chain grants,
  # or "None". Skill overrides this to let SKILL.md frontmatter win.
  def license
    effective_license.presence || "None"
  end

  # The frontmatter this file carries: what its payload keeps beside the body
  # (ContentItem::Frontmatter), or a block still at the top of the body of a
  # payload whose frontmatter was never split off. Subclasses that source content
  # differently (e.g. Skill reads SKILL.md) override this.
  def frontmatter
    @frontmatter ||= stored_frontmatter.presence || ContentItem::Frontmatter.parse(payload["body"].to_s)[:user_frontmatter]
  end

  # The body as an editor shows it. Frontmatter is never text to edit: a
  # block still at the top of the body is read as frontmatter and left out.
  def editable_body
    return payload["body"].to_s if stored_frontmatter.present?

    ContentItem::Frontmatter.parse(payload["body"].to_s)[:body]
  end

  def stored_frontmatter
    stored = payload["user_frontmatter"]
    stored.is_a?(Hash) ? stored : {}
  end

  # Delegate ActiveModel/Rails interface methods to underlying item
  # These are needed for form helpers, routing, and other Rails integrations
  delegate :to_key, :to_param, :persisted?, :model_name, to: :item

  # Delegate GlobalID methods for Turbo Streams and ActionCable
  # Turbo Streams uses to_gid_param to generate stream names
  delegate :to_gid, :to_gid_param, :to_global_id, :to_sgid, :to_sgid_param, :to_signed_global_id, to: :item

  # Facades may load a single ContentItem by identity, but may not act as query objects.
  # So this helper is okay:
  def self.load(id)
    item = ContentItem.active.find(id)
    raise ArgumentError, "Expected #{kind}, got #{item.kind}" unless item.kind == kind
    facade_from(item)
  end

  ActiveSupport.run_load_hooks(:content_item_facade, self)
end
