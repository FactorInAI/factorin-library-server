# frozen_string_literal: true

# The single source of per-kind metadata for content items: what a kind's
# files are called, which classes play each role for it, and what a row of it
# wears in a list. Downstream code (the managers, the view components, any
# surface that maps paths to kinds) reads this rather than keeping a case/when of
# its own. Adding a kind is an entry here plus the migration, facade, indexer
# and manager it names.
#
# Skills are not a kind: a skill is a Folder with kind "skill" whose subtree
# holds ordinary content items (see Folder and the Skill facade).
#
# Class names are strings resolved on demand so this constant is safe to
# define at load time; the `*_class` readers are the only place in the app
# that constantizes one, and the only strings they can ever resolve are the
# frozen literals below.
ContentKind = Struct.new(
  :name, :body_in_payload, :extension, :manager_class_name,
  :facade_class_name, :indexer_class_name, :index_class_name, :sprite_icon,
  :badge
) do
  def manager_class = manager_class_name.constantize

  def facade_class = facade_class_name.constantize

  def indexer_class = indexer_class_name.constantize

  def index_class = index_class_name.constantize

  # Whether a version's payload carries this kind's bytes, or only points at
  # them. True for the markdown kinds, false for an attachment, whose payload
  # holds an AttachmentPointer into object storage.
  #
  # Anything reading bytes must go through the facade (#body), which knows the
  # difference. This predicate is for the callers that additionally have to
  # decide whether the result is TEXT — safe to re-encode, to precede with
  # frontmatter, to end with a newline. A PNG is none of those.
  def body_in_payload? = !!body_in_payload
end

# Constants assigned inside a Struct.new block land on Object, so the registry
# itself is defined here, on the class.
class ContentKind
  ROLES = %i[manager_class facade_class indexer_class index_class].freeze

  # The class playing one of ROLES for this kind. Defined here, not in the
  # Struct.new block above: a constant named inside that block resolves
  # lexically against Object, so ROLES would not be found from there.
  def class_for(role)
    raise ArgumentError, "Unknown role: #{role}" unless ROLES.include?(role.to_sym)
    public_send(role)
  end

  ALL = [
    new(
      name: "prompt",
      body_in_payload: true,
      extension: ".md",
      manager_class_name: "PromptManager",
      facade_class_name: "Prompt",
      indexer_class_name: "PromptIndexer",
      index_class_name: "PromptIndex",
      # A prompt is a plain markdown file, so it wears the same icon a note
      # does. What tells them apart is a word — read rather than learned, and
      # it leaves a prompt looking like the file it is.
      sprite_icon: "file",
      badge: "Prompt"
    ),
    new(
      name: "note",
      body_in_payload: true,
      extension: ".md",
      manager_class_name: "NoteManager",
      facade_class_name: "Note",
      indexer_class_name: "NoteIndexer",
      index_class_name: "NoteIndex",
      # From the status sprite: a note is the kind an AI-status marker lands on, and
      # sharing that canvas is what stops the row jumping when one appears.
      # No badge — a markdown file is a note unless it says otherwise.
      sprite_icon: "file",
      badge: nil
    ),
    # An attachment is a file whose bytes are not text: its payload points at
    # object storage instead of carrying a body. It has a page like everything
    # else — its own library path — which previews what can be previewed and
    # hands over the bytes for the rest.
    new(
      name: "attachment",
      body_in_payload: false,
      # An attachment's extension is whatever the bytes are; the app has no
      # opinion and must not impose one.
      extension: nil,
      manager_class_name: "AttachmentManager",
      facade_class_name: "Attachment",
      indexer_class_name: "AttachmentIndexer",
      index_class_name: "AttachmentIndex",
      # No mark of its own: an attachment's identity *is* its file type, so it
      # keeps the extension-derived icon Ui::FileIconComponent picks.
      sprite_icon: nil,
      badge: nil
    )
  ].each(&:freeze).freeze

  BY_NAME = ALL.index_by(&:name).freeze
  NAMES = ALL.map(&:name).freeze

  # ContentKind["note"] — raises for a kind that does not exist.
  def self.[](kind)
    BY_NAME.fetch(kind.to_s) { raise ArgumentError, "Unknown kind: #{kind}" }
  end

  def self.known?(kind) = BY_NAME.key?(kind.to_s)
end
