# frozen_string_literal: true

# Where a mirror comes from: the repository, the ref and subtree it follows,
# the commit it is at and when it was synced, Sync, and on the mirror's own
# page its settings (Mirrors::SettingsComponent): shown as they are, and
# fields of the page's form in its Edit mode, saved with it
# (ContentItemControl#save_mirror_settings). A setting is never thrown on its
# own, so every one is changed the same way, the way the new mirror's form
# sets them.
#
# Drawn on the mirror's own page, and on the page of a file inside one, which
# only says whose bytes these are (no sync_path).
#
# A source is written when the mirror is made and never after, so its fields
# are offered once: on the page that makes the mirror (Folders::PageComponent,
# given `form:`), nested under the folder's form as git_source_attributes.
# Changing a source after the fact has no coherent meaning: repointing a
# mirror does not migrate the folder, it makes the next sync overwrite it from
# somewhere else. The answer is a new mirror.
#
# A host adds to the new mirror's fields from a module prepended through the
# :mirrors_source_component load hook, reading #git_source, #form, #library
# and #user:
#
#   notice            what is drawn first, under the Source label
#   credential_field  what the repository is cloned with
#                     (Mirrors::FieldsSlot, given the nested form builder).
#                     Empty, the mirror is cloned with the token the host's
#                     configuration supplies (FactorinLibrary.config.git_token),
#                     and the form says so.
#
# and to the source of a mirror that is, for a host that writes a mirror's
# changes to its repository (FactorinLibrary.config.mirror_writer):
#
#   saved_to          one line saying where a change made here goes, drawn
#                     under the ref wherever the source is. Nil, as here, for
#                     a mirror that is read-only.
#   extra_settings    what else is set on the mirror, drawn under Sync nightly
#                     on the mirror's own page (Mirrors::FieldsSlot, given
#                     the nested fields in Edit mode and nil otherwise, so a
#                     setting is a field there and shown as it is elsewhere).
#                     What it posts, the host permits and saves
#                     (ContentItemControl#extra_mirror_settings,
#                     #apply_mirror_settings).
class Mirrors::SourceComponent < FactorinLibrary::Component
  renders_one :notice
  renders_one :credential_field, Mirrors::FieldsSlot
  renders_one :extra_settings, Mirrors::FieldsSlot

  # mirror: the Folder that is the mirror, or is about to be one.
  # form: the folder's form, on the page that makes the mirror, where an
  #   unsaved mirror draws the fields that say where it comes from; and on a
  #   mirror's own page in Edit mode, where its settings are fields.
  # library, user: the library the mirror is made in and the person making
  #   it, which a host's credential_field reads.
  # sync_path: where Sync posts, offered when the viewer can_sync.
  # can_sync: whether this viewer may sync the mirror. A membership question,
  #   not an editing one: a member inside a mirror edits nothing and still
  #   syncs it.
  # refresh_url, refresh_frame: where the Syncing badge looks for the end of a
  #   sync (Mirrors::SyncBadgeComponent).
  def initialize(mirror:, form: nil, library: nil, user: nil, sync_path: nil,
    can_sync: false, refresh_url: nil, refresh_frame: nil, container_classes: nil)
    @mirror = mirror
    @form = form
    @library = library
    @user = user
    @sync_path = sync_path
    @can_sync = can_sync
    @refresh_url = refresh_url
    @refresh_frame = refresh_frame
    @container_classes = container_classes
  end

  attr_reader :mirror, :form, :library, :user, :sync_path, :refresh_url,
    :refresh_frame, :container_classes

  # Whether the mirror's settings are fields in Edit mode: a library role
  # that edits, never a grant inside (ContentItemControl#mirror_settings).
  def settings_editable?
    LibraryRole.for(user, library || mirror.library)&.permits?(:edit) || false
  end

  # The fields of a mirror being made, rather than the source of one that is.
  def new_record? = mirror.new_record? && form.present?

  # A mirror that is, on its own page in Edit mode: its settings are fields.
  def editing? = !mirror.new_record? && form.present? && own_page?

  def git_source
    new_record? ? (@new_git_source ||= mirror.build_or_find_git_source(source: "github")) : mirror.git_source
  end

  # Nothing to read about a source that is not there.
  def render? = new_record? || !!git_source&.github?

  def show_sync_button? = sync_path.present? && @can_sync

  # Deep link into the repository at the configured ref and path.
  def link_url
    git_source.github_tree_url ||
      "#{git_source.source_url}/tree/#{git_source.ref}/#{git_source.source_path}".chomp("/")
  end

  # "cloudflare/skills" reads as a repository; the URL it came from reads as a
  # URL. The link still goes to the same place.
  def repo_label = git_source.github_slug.presence || git_source.source_url

  # What of the repository this follows: the ref, and the subtree when it is
  # not the whole thing.
  def ref_summary = [git_source.ref, git_source.subtree_path].compact_blank.join(" · ")

  def sync_confirm
    t("factorin_library.mirrors.sync_confirm", name: mirror.name, ref: git_source.ref)
  end

  # Where a change made under the mirror goes, for a host that says.
  def saved_to = nil

  # The mirror's own page, where its settings are, and not a file's inside it.
  def own_page? = sync_path.present?

  # "at 1a2b3c4 · synced 3 hours ago", or the honest alternative.
  def sync_status
    return t("factorin_library.mirrors.never_synced") unless git_source.synced?

    t("factorin_library.mirrors.synced", sha: git_source.short_head_commit_sha, time: helpers.time_ago_in_words(git_source.synced_at))
  end

  ActiveSupport.run_load_hooks(:mirrors_source_component, self)
end
