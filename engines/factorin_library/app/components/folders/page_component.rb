# frozen_string_literal: true

# A folder's own page — and a skill's, because a skill is a folder.
#
# Everything a folder decides for the things inside it lives here: its name,
# its license and whether it is a skill. A skill decides more — a
# description and the integrations it needs — but it decides them in the same
# place, on the same page, with the same Edit / Save / Cancel above them.
#
# What is *not* here is SKILL.md's prose. The manifest is a file in the skill
# and has its own page like every other file in it; a page that edited both
# would be the folder and one of its files at once, and would read as
# SKILL.md's.
#
# Deliberately not ContentItems::PageComponent with another kind bolted on.
# That component branches on kind in a dozen places to ask "is this a file?",
# and the answer here is no. What the two share is already components — the path
# bar, the scroll pane, the title, the license selector, the tabs — so this
# composes the same pieces rather than copying them.
#
# A host adds to it from a module prepended through the
# :folders_page_component load hook, reading #folder, #skill, #user, #access
# and #readonly?:
#
#   notices            what the host has to say about the folder, drawn
#                      above its name
#   property_sections  sections among the folder's fields
#                      (Pages::PropertySection), given the form and whether
#                      the page is read-only. A section that has something
#                      to edit is what offers Edit on a row whose own fields
#                      are the repository's.
#   live_updates       what keeps the page live while it is open
#                      (Pages::LiveUpdates)
#
# Making a mirror, the page draws the fields that say where it comes from
# (Mirrors::SourceComponent), which a host adds to through that component's
# own hook.
class Folders::PageComponent < FactorinLibrary::Component
  renders_many :notices
  renders_many :property_sections, Pages::PropertySection
  renders_one :live_updates, Pages::LiveUpdates

  # skill  — the facade, when this folder is one and already exists.
  # making — for an unsaved folder, what is being made: :folder, :skill or
  #          :mirror. It is the same page either way; making one is the state
  #          it is in before it has anything to show.
  # placeable — whether the viewer may rename or move the folder itself, which
  #             is asked of the folder holding it (ContentAccess::ON_ITSELF):
  #             false on the folder a grant is on, whose name and place stay
  #             its parent's while everything else on the page is theirs.
  # annotatable — whether the viewer may change the folder's metadata
  #               (ContentAccess#annotatable?), which a mirror does not close.
  # archivable — whether Delete is offered (ContentAccessControl#viewer_archivable).
  # access — the viewer's ContentAccess on the folder, which the tabs and a
  #          host's sections read.
  def initialize(folder:, form_object:, library:, skill: nil, readonly: true,
    viewer_editable: true, making: nil, histories: true, member: nil,
    annotatable: nil, placeable: true, archivable: true, access: nil, user: nil)
    @folder = folder
    @form_object = form_object
    @library = library
    @skill = skill
    @readonly = readonly
    @viewer_editable = viewer_editable
    @histories = histories
    @member = member
    @annotatable = annotatable
    @making = making&.to_sym
    @placeable = placeable
    @archivable = archivable
    @access = access
    @user = user
  end

  attr_reader :access

  # The person looking.
  def user = @user || helpers.current_user

  def archivable? = @archivable

  # Where the folder is put back to a point in time, for a viewer whose role
  # restores here (ContentAccess, `restore`). A read-only mirror's contents
  # are the repository's, so one is never offered it.
  def restore_url
    return unless folder.persisted? && !folder.contents_read_only? && access&.allows?(:restore)

    helpers.library_restore_folder_path(@library.slug, id: folder.id)
  end

  def placeable? = @placeable

  attr_reader :folder, :form_object, :library, :skill, :readonly, :viewer_editable

  def download_url = helpers.library_path(skill || folder, mode: :download)

  def download_label = (skill? ? I18n.t("factorin_library.folders.download.skill") : I18n.t("factorin_library.folders.download.folder"))

  def new_record? = folder.new_record?

  # A skill is a folder whose kind says so, which is true before it is saved.
  def skill? = skill.present? || folder.kind == "skill"

  def making_mirror? = new_record? && @making == :mirror

  # Nothing to read yet, so nothing to be readonly about.
  def readonly? = !new_record? && readonly

  def viewer_editable? = viewer_editable

  # Whether the viewer belongs to the library. Inside a mirror a member edits
  # nothing and still syncs it and keeps the options menu's read-only rows, so
  # those ask this. nil follows viewer_editable.
  def member? = @member.nil? ? !!viewer_editable? : !!@member

  def editing? = new_record? || (viewer_editable? && !readonly?)

  # Local metadata — what the folder's sections hold, its place in a host's
  # lists — is ours rather than the repository's, so a mirror does not close it
  # and the depth the folder sits at is not the question
  # (ContentAccess#annotatable?). nil follows #member?.
  def annotatable? = @annotatable.nil? ? member? : !!@annotatable

  # The way in: either the ordinary edit rights, or a section with something
  # of the viewer's own to change on a row whose bytes are the repository's.
  # A section answers that itself (Pages::PropertySection#edits?), so a page
  # with no such section offers no Edit that would edit nothing.
  def edit_offered? = viewer_editable? || (!new_record? && property_sections.any?(&:edits?))

  # A folder under a mirror — the mirror itself, or anything inside it — holds
  # the repository's bytes, so what the repository owns stays readonly even in
  # edit mode: a skill's manifest, above all.
  #
  # Its ROW is a different question, and the answer is the same for every mirror
  # root, skill or not: the name, the place and the license are the person's
  # (Folder#local_edits_forbidden?), and everything below the root is the
  # repository's.
  def in_mirror? = folder.in_mirror?

  def row_read_only? = folder.read_only?

  def mirror? = folder.mirror?

  # The manifest — a skill's description, and SKILL.md itself — is a file in the
  # skill, so it belongs to the repository anywhere under a mirror, the root
  # included. Everything the ROW owns (name, place, license) asks #editing?,
  # which at a mirror root is the same question as anywhere else: the line
  # Folder#local_edits_forbidden? draws is the root, not the skill.
  def content_editing? = editing? && !in_mirror?

  # The folder an inherited license comes from, or nil when this row sets one
  # of its own or nothing above it does. Display only — the form still seeds
  # from the row's own column, so an untouched save never copies it down.
  def inherited_license_from
    return nil if form_object.license.present? && form_object.license != "None"

    anchor = new_record? ? folder.parent : folder
    source = anchor&.license_source
    (source == folder) ? nil : source
  end

  # ── The git section ──────────────────────────────────────────────────────
  #
  # A mirror shows where it comes from, offers Sync, and shows its settings,
  # which are fields of the page's form in Edit mode (Mirrors::SourceComponent).
  # A folder inside one says which mirror it belongs to. A folder under
  # nobody's git says nothing: a source is written when the folder is created
  # and never after, so there is nothing here to fill in.

  # The mirror a folder inside one is synced from — nil for the mirror itself.
  def synced_from_mirror
    return nil if mirror?
    folder.enclosing_mirror
  end

  # Where a change made under `mirror` goes, for a host that writes it to
  # the repository (Mirrors::SourceComponent#saved_to); nil for a mirror
  # that is read-only.
  def mirror_saved_to(mirror) = Mirrors::SourceComponent.new(mirror: mirror).saved_to

  # Forced on purpose. FolderGitSyncer's default is a fast-forward: it compares
  # the remote HEAD against the SHA it last recorded and, when they match,
  # returns without cloning. That is the right shape for the nightly job — one
  # round trip, no clone, no work — but it is blind to the local tree, so a
  # mirror that has drifted from its repository stays drifted however many
  # times a person clicks Sync, and reports success each time.
  #
  # A person clicking Sync is not asking "is there a newer commit", they are
  # asking for the mirror to match the repository. So the button reconciles and
  # SyncMirrorsJob keeps the cheap path.
  def sync_path
    skill? ? helpers.git_sync_skill_path(skill, force: 1) : helpers.git_sync_folder_path(folder, force: 1)
  end

  # ── Addresses ────────────────────────────────────────────────────────────

  # A folder's address ends in a slash, the way it does everywhere a path is
  # written: it is a place, and the trailing slash is what says so. One that
  # does not exist yet is named by where it is going and what it will be until
  # it is named — "Docs/Untitled folder/", "/untitled-skill/" at the root —
  # like every other new thing in the library.
  def file_path
    return "#{folder.path}/" unless new_record?

    placeholder = skill? ? ContentItem.untitled_name("skill") : I18n.t("factorin_library.folders.untitled")
    "#{folder.parent&.path}/#{placeholder}/"
  end

  def library_path(**) = LibraryPathBuilder.page_path(folder.path, library: library.slug, **)

  # A skill posts to its own controller, which knows how to write frontmatter
  # and folder columns in one write; a plain folder posts to the folders
  # collection or to its own library path.
  def form_url
    return helpers.scoped_collection_path(:skill) if new_record? && skill?
    return helpers.folders_path if new_record?

    skill? ? helpers.skill_path(skill) : library_path
  end

  def form_method = new_record? ? :post : :patch

  def submit_label = (new_record? ? I18n.t("factorin_library.folders.create") : I18n.t("factorin_library.folders.save"))

  def edit_path = library_path(mode: :edit)

  # Back to the interstitial it was reached from, which is the only thing
  # canceling a thing that does not exist yet can mean.
  def cancel_path
    return library_path unless new_record?

    if skill?
      helpers.new_skill_path(folder_id: folder.parent_id)
    else
      helpers.library_new_folder_path(library.slug, folder_id: folder.parent_id)
    end
  end

  def form_scope = skill? ? :skill : :folder

  # ── Chrome ───────────────────────────────────────────────────────────────

  def main_tab = (skill? ? I18n.t("factorin_library.folders.main_tab.skill") : I18n.t("factorin_library.folders.main_tab.folder"))

  # A thing that does not exist yet has nothing to keep, so no tabs over it —
  # the same rule a new note follows.
  def tabbed? = !new_record?

  def histories? = @histories

  def storage_key = "#{form_scope}-#{new_record? ? "new" : folder.id}"

  ActiveSupport.run_load_hooks(:folders_page_component, self)
end
