# frozen_string_literal: true

# Where a library node lives, for a controller and the views it renders.
#
# The page of any node (a note, a prompt, an attachment, a skill, a file
# inside a skill) is the library slug followed by that node's own path, and a
# verb rides in `mode` rather than as a segment. Every show, edit and
# download helper below is that one call under the name its callers already
# use, so nothing that links to a thing has to know what kind of thing it is.
# A folder is the exception: its verbs key by id, because a rename rewrites
# its path and every descendant's.
module LibraryPaths
  extend ActiveSupport::Concern

  included do
    helper_method :library_path, :scoped_path, :scoped_collection_path, :not_found_redirect_path
    helper_method :prompt_path, :edit_prompt_path, :new_prompt_path, :upload_prompts_path, :search_prompts_path
    helper_method :notes_path, :note_path, :edit_note_path, :new_note_path, :upload_notes_path
    helper_method :attachments_path, :attachment_path, :new_attachment_path, :edit_attachment_path, :view_attachment_path
    helper_method :folders_path, :folder_path, :git_sync_folder_path
    helper_method :skill_path, :edit_skill_path, :git_sync_skill_path, :rollback_version_skill_path,
      :new_skill_path, :upload_skills_path, :search_skills_path
    helper_method :skill_file_path, :edit_skill_file_path, :skill_files_path, :upload_skill_files_path,
      :skill_file_action_path, :new_skill_file_path
  end

  private

  def library_path(node, mode: nil, **params)
    LibraryPathBuilder.page_path(node, library: library_slug_for(node), mode: mode, **params)
  end

  # Member path for any library node. Pass kind: explicitly to decouple from
  # the item's class name (e.g. when called with an *Index object).
  #
  #   scoped_path(@prompt, kind: :prompt)              # → the prompt's page
  #   scoped_path(@skill, action: :edit, kind: :skill) # → the same page, editing
  #
  # `kind` picks the route for exactly one thing: a folder, which is keyed by
  # id. Everything else addresses itself by its own path.
  def scoped_path(item, kind:, action: nil, **)
    return library_path(item, mode: action, **) unless kind.to_sym == :folder

    pre = action ? "#{action}_" : ""
    send(:"library_#{pre}folder_path", library_slug_for(item), item, **)
  end

  # Collection / non-member path (new, search, index, upload …).
  #
  #   scoped_collection_path(:prompts)               # → the prompt listing
  #   scoped_collection_path(:prompt, action: :new)  # → the form that makes one
  #
  # A kind is a filter on the library root and a thing you can make there, so
  # these hang off /:library with ?kind= rather than claiming the kind's name
  # at the top of the library. A folder is the exception again: it is not a
  # kind of content item and keeps its own id-keyed routes.
  def scoped_collection_path(kind, action: nil, **params)
    one = kind.to_s.singularize
    return folder_collection_path(kind, action, **params) if one == "folder"

    params[:mode] = action if action
    params[:kind] = one
    library_root_path(current_library.slug, **params)
  end

  # Where a request for something that is not there goes: the library's own
  # page.
  def not_found_redirect_path = library_root_path(current_library.slug)

  def folder_collection_path(kind, action, **)
    pre = action ? "#{action}_" : ""
    send(:"library_#{pre}#{kind}_path", current_library.slug, **)
  end

  def library_slug_for(item)
    if item.respond_to?(:library_slug) && item.library_slug.present?
      item.library_slug
    elsif item.respond_to?(:library) && item.library
      item.library.slug
    else
      current_library.slug
    end
  end

  # ── Prompt paths ─────────────────────────────────────────────────────────

  def prompt_path(prompt = @prompt) = library_path(prompt)

  def edit_prompt_path(prompt = @prompt) = library_path(prompt, mode: :edit)

  def new_prompt_path(**) = scoped_collection_path(:prompt, action: :new, **)

  def upload_prompts_path = scoped_collection_path(:prompts, action: :upload)

  def search_prompts_path = scoped_collection_path(:prompt, action: :search)

  # ── Note paths ───────────────────────────────────────────────────────────

  def notes_path = scoped_collection_path(:notes)

  def note_path(note = @note) = library_path(note)

  def edit_note_path(note = @note) = library_path(note, mode: :edit)

  def new_note_path(**) = scoped_collection_path(:note, action: :new, **)

  def upload_notes_path = scoped_collection_path(:notes, action: :upload)

  # ── Attachment paths ─────────────────────────────────────────────────────
  #
  # An attachment is bytes, so its editor opens only for the ones that are
  # text (AttachmentsController#edit turns the rest away) and saving is a new
  # version, exactly as re-uploading the file would be.

  def attachments_path = scoped_collection_path(:attachments)

  def attachment_path(attachment = @attachment) = library_path(attachment)

  def new_attachment_path(**) = scoped_collection_path(:attachment, action: :new, **)

  def edit_attachment_path(attachment = @attachment) = library_path(attachment, mode: :edit)

  # The bytes inline, which is what the preview and "View in browser" want.
  def view_attachment_path(attachment = @attachment) = library_path(attachment, mode: :download)

  # ── Folder paths ─────────────────────────────────────────────────────────

  def folders_path = scoped_collection_path(:folders)

  def folder_path(folder = @folder) = scoped_path(folder, kind: :folder)

  # Takes options so a caller can ask for a forced sync (?force=1): see
  # Mirrors::SourceComponent#sync_path for why the button does.
  def git_sync_folder_path(folder = @folder, **) = scoped_path(folder, kind: :folder, action: :git_sync, **)

  # ── Skill paths ──────────────────────────────────────────────────────────

  def skill_path(skill = @skill) = library_path(skill)

  def edit_skill_path(skill = @skill) = library_path(skill, mode: :edit)

  def git_sync_skill_path(skill = @skill, **) = library_path(skill, mode: :git_sync, **)

  # Whole-skill rollback: the skill's page, mode rollback_version, with the
  # target version in the query the same way the mode rides there.
  def rollback_version_skill_path(skill = @skill, version_number:)
    LibraryPathBuilder.page_path(skill, library: library_slug_for(skill),
      mode: :rollback_version, version_number: version_number)
  end

  def new_skill_path(**) = scoped_collection_path(:skill, action: :new, **)

  def upload_skills_path = scoped_collection_path(:skills, action: :upload)

  def search_skills_path = scoped_collection_path(:skill, action: :search)

  # ── Skill file paths ─────────────────────────────────────────────────────
  #
  # A file inside a skill is an ordinary content item at its own path (the
  # skill's path plus the file's path within it) so it addresses itself the
  # way every other node does.

  def skill_file_path(skill = @skill, file_path: "SKILL.md", mode: nil, **)
    LibraryPathBuilder.page_path(File.join(skill.path, file_path),
      library: library_slug_for(skill), mode: mode, **)
  end

  def edit_skill_file_path(skill = @skill, file_path: nil, **)
    skill_file_path(skill, file_path: file_path, mode: :edit, **)
  end

  def skill_files_path(skill = @skill)
    library_path(skill, mode: :create_file)
  end

  def upload_skill_files_path(skill = @skill)
    library_path(skill, mode: :upload_file)
  end

  def skill_file_action_path(skill = @skill, file_path: nil, **)
    skill_file_path(skill, file_path: file_path, **)
  end

  def new_skill_file_path(skill = @skill, directory: nil, form: nil, **params)
    params[:directory] = directory if directory.present?
    params[:form] = form if form.present?
    LibraryPathBuilder.page_path(skill.path, library: library_slug_for(skill),
      mode: :new_file, **params)
  end
end
