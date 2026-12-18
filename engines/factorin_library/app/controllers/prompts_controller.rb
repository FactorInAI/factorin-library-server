# A prompt's pages. What a prompt has and a note does not (its schemas and
# the skills it requires) is written here; everything else comes from
# ContentItemActions.
#
# A host adds to a save through the named calls ContentItemControl lists
# (what else a prompt carries, what else it requires), answered by a module
# it includes through the :prompts_controller load hook.
class PromptsController < FactorinLibrary::ApplicationController
  include ContentItemControl
  include ContentItemUploading
  include ContentKindIndex
  include FolderDestination
  # After FolderDestination: ContentMoving overrides its default_destination_folder_id.
  include ContentMoving
  include ContentAccessControl
  include LibraryPaths
  include ContentItemActions
  include RequirementsEditing

  # show, download, new, edit, destroy, accept and convert come from
  # ContentItemActions. What stays here is what a prompt has and a note does
  # not: schemas and skill requirements.
  content_item_kind :prompt, form: PromptForm, serializer: PromptSerializer

  # The actions that answer for one record, and so for a member's role on it
  # (GrantScoped): a custom member reaches these and nothing else here, and a
  # write is open to anyone a grant lets write in the folder.
  # #index lists only the rows the person can open (ContentKindIndex).
  grant_scoped_reads :show, :download, :read, :index
  grant_scoped_writes :new, :create, :upload, :edit, :update, :destroy, :move, :convert, :accept

  # The library's prompts, narrowed to what the person reaches.
  def index = render_content_index(:prompt, PromptIndex)

  # Markdown dropped on the prompt interstitial becomes a prompt, not a note:
  # which kind a file becomes is the form's answer, and this form makes
  # prompts. Anything that is not markdown is still an attachment — bytes are
  # bytes wherever they land.
  def upload
    folder = destination_folder(params[:folder_id])

    import_uploaded_files(
      kind: "prompt",
      retry_path: new_prompt_path,
      index_path: scoped_collection_path(:prompt),
      destination: ->(prompt) { prompt_path(prompt) }
    ) do |name:, body:, frontmatter:|
      PromptManager.create!(
        library: current_library,
        name: name,
        user: current_user,
        body: body,
        user_frontmatter: frontmatter,
        folder: folder,
        source: "upload"
      )
    end
  end

  def create
    @prompt = @content_item_record = PromptManager.create!(
      library: current_library,
      name: prompt_params[:name],
      user: current_user,
      **posted_body_attrs(prompt_params[:body]),
      input_schema: parse_schema(prompt_params[:input_schema]),
      output_schema: parse_schema(prompt_params[:output_schema]),
      **extra_settings,
      folder: destination_folder
    )

    sync_requirements(@prompt)
    after_content_saved(@prompt)

    respond_to_create(@prompt)
  rescue => e
    log_and_report(e, action: "creation", redirect_url: new_prompt_path)
  end

  def update
    if keeping_both?(prompt_params)
      # A schema the form did not post is the prompt's own, in the copy too.
      kept = {input_schema: @prompt.input_schema, output_schema: @prompt.output_schema}.merge(posted_prompt_attrs.compact)
      return keep_both(**kept) { |copy| sync_requirements(copy) }
    end

    opened_on!(@prompt.item, prompt_params)
    # One transaction for everything the form writes: the guarded save holds
    # the prompt's row (VersionGuard), and the move and the pickers' write
    # land under the same hold, so no other writer's requirements arrive
    # between the save and the pickers' write to be replaced by an older
    # choice.
    saving_content(@prompt.item) do
      PromptManager.update!(
        item_id: @prompt.id,
        user: current_user,
        name: prompt_params[:name],
        base_version: prompt_params[:base_version],
        **posted_prompt_attrs
      )
      move_to_selected_folder
      sync_requirements(@prompt)
    end
    after_content_saved(@prompt)

    respond_to_update
  rescue VersionGuard::Stale => e
    respond_to_stale(e, prompt_params)
  rescue => e
    log_and_report(e, action: "update", redirect_url: edit_prompt_path(@prompt))
  end

  def search
    query = params[:q].to_s.strip
    prompt_indexes = PromptIndex
      .where(library: current_library)
      .search_by_name(query)
      .order(:path)

    # Always respond with JSON (called via JavaScript)
    render json: {
      prompts: prompt_indexes.map { |p|
        PromptIndexSerializer.new(p).as_json.merge(path: prompt_path(p))
      }
    }
  end

  private

  def prompt_params
    params
      .fetch(:prompt, {})
      .permit(:name, :body, :input_schema, :output_schema, :folder_id, :skill_requirement_ids,
        :base_version, :base_item_id, :keep_both, *extra_permitted_params)
  end

  # What the edit form posts of the prompt itself: its body and frontmatter,
  # the schemas it sent, and what a host keeps in a prompt besides. A save
  # writes it over the prompt, and "Keep both" into a copy.
  def posted_prompt_attrs
    {
      **posted_body_attrs(prompt_params[:body], @prompt),
      input_schema: (prompt_params.key?(:input_schema) ? parse_schema(prompt_params[:input_schema]) : nil),
      output_schema: (prompt_params.key?(:output_schema) ? parse_schema(prompt_params[:output_schema]) : nil),
      **extra_settings
    }
  end

  # Every picker in one write, so a save adds one version for its
  # requirements: the skills here, and whatever else a host's pickers chose
  # (#extra_requirements). The choice is written into the prompt's
  # frontmatter and the indexer derives the rows.
  def sync_requirements(prompt)
    item = prompt.item.reload
    skills = chosen_skills(item)
    remove = removed_requirements(:prompt)
    extra = extra_requirements(item).compact
    return if skills.nil? && remove.empty? && extra.empty?

    RequirementsDeclarationWriter.write!(item, user: current_user, skills: skills, remove: remove, **extra)
  end

  # A skill path cannot cross libraries, so only this library's skills may be
  # required. nil when the form sent no skill picker, or the choice it shows.
  def chosen_skills(item)
    raw = prompt_params[:skill_requirement_ids]
    return unless raw.present?

    ids = raw.is_a?(String) ? JSON.parse(raw) : Array(raw)
    skills = Folder.active.skills.where(library: current_library, id: ids.select(&:present?)).to_a
    skills unless skills.map(&:id).sort == item.content_requirements.skills.resolved.pluck(:requirement_id).sort
  rescue JSON::ParserError
    nil
  end

  def parse_schema(schema_param)
    return {} if schema_param.blank?
    return schema_param if schema_param.is_a?(Hash)

    # Parse JSON string
    JSON.parse(schema_param)
  rescue JSON::ParserError
    {}
  end

  ActiveSupport.run_load_hooks(:prompts_controller, self)
end
