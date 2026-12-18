# frozen_string_literal: true

require "test_helper"
require "zip"

class PromptsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("prompter")
    @library = create_library!(name: "Prompts", owner: @admin)
    @skill_a = create_skill!(library: @library, name: "data-analysis")
    @skill_b = create_skill!(library: @library, name: "github-search")
    @tasks = create_folder!(library: @library, name: "tasks")
    @prompt = create_requiring_prompt!(library: @library, name: "Test Prompt One.md",
      skills: ["data-analysis/SKILL.md", "github-search/SKILL.md"])
    sign_in @admin
  end

  def prompts_in_library = ContentItem.where(library: @library, kind: "prompt")

  def prompts_url
    library_root_url(@library.slug, kind: "prompt")
  end

  def prompt_url(prompt)
    library_item_url(@library.slug, prompt.to_param)
  end

  def new_prompt_url
    library_root_url(@library.slug, mode: "new", kind: "prompt")
  end

  def edit_prompt_url(prompt)
    library_item_url(@library.slug, prompt.to_param, mode: "edit")
  end

  def search_prompts_url(options = {})
    library_root_url(@library.slug, mode: "search", kind: "prompt", **options)
  end

  def upload_prompts_url
    library_root_url(@library.slug, mode: "upload", kind: "prompt")
  end

  def md_upload(filename, content, content_type: "text/markdown")
    Rack::Test::UploadedFile.new(StringIO.new(content), content_type, original_filename: filename)
  end

  test "uploading markdown here makes prompts, not notes" do
    assert_difference(-> { prompts_in_library.count }, 2) do
      assert_no_difference(-> { ContentItem.where(library: @library, kind: "note").count }) do
        post upload_prompts_url, params: {
          files: [md_upload("Summarize.md", "Summarize {{input}}"),
            md_upload("classify.md", "---\nlicense: MIT\n---\nClassify it")]
        }
      end
    end

    uploaded = ContentItem.find_by!(library: @library, name: "classify.md")
    assert_equal "MIT", uploaded.current_payload.dig("user_frontmatter", "license"),
      "a license line is the file's own frontmatter, not an item field"
  end

  # Bytes are bytes wherever they land: the rule that a non-markdown file is an
  # attachment is the drive's, not the form's.
  test "a non-markdown file uploaded here is still an attachment" do
    assert_difference(-> { ContentItem.where(library: @library, kind: "attachment").count }, 1) do
      post upload_prompts_url, params: {files: [md_upload("logo.png", "\x89PNG", content_type: "image/png")]}
    end
  end

  test "should create prompt" do
    assert_difference(-> { prompts_in_library.count }) do
      post prompts_url, params: {prompt: {body: @prompt.body, input_schema: "{}", name: "New Unique Prompt Title", output_schema: "{}"}}
    end

    assert_response :redirect
    assert_match(%r{/#{@library.slug}/New%20Unique%20Prompt%20Title\.md\z}, @response.redirect_url)
  end

  test "should create prompt with valid schemas" do
    input_schema = {
      "type" => "object",
      "properties" => {
        "name" => {"type" => "string", "description" => "User name"},
        "age" => {"type" => "integer"}
      },
      "required" => ["name"]
    }

    output_schema = {
      "type" => "object",
      "properties" => {
        "greeting" => {"type" => "string", "description" => "Personalized greeting"}
      }
    }

    assert_difference(-> { prompts_in_library.count }) do
      post prompts_url, params: {
        prompt: {
          name: "Test with Schemas",
          body: "Test content",
          input_schema: input_schema.to_json,
          output_schema: output_schema.to_json
        }
      }
    end

    # Find by searching ContentItems with the name
    created_item = prompts_in_library.find_by(name: "Test with Schemas.md")
    assert_not_nil created_item, "Created prompt should exist"
    created_prompt = Prompt.new(created_item)
    assert_equal input_schema, created_prompt.input_schema
    assert_equal output_schema, created_prompt.output_schema
  end

  test "should show prompt with schemas" do
    schema = {"type" => "object", "properties" => {"topic" => {"type" => "string"}}}
    prompt_with_schemas = create_prompt!(library: @library, name: "Prompt with Schemas.md",
      input_schema: schema, output_schema: schema)
    get prompt_url(prompt_with_schemas)
    assert_response :success
  end

  test "should update prompt" do
    patch prompt_url(@prompt), params: {prompt: {body: @prompt.body, input_schema: "{}", name: @prompt.name, output_schema: "{}"}}
    assert_redirected_to prompt_url(@prompt)
  end

  test "should update prompt with schemas" do
    new_schema = {
      "type" => "object",
      "properties" => {
        "email" => {"type" => "string", "description" => "User email"}
      },
      "required" => ["email"]
    }

    patch prompt_url(@prompt), params: {
      prompt: {
        input_schema: new_schema.to_json
      }
    }

    assert_redirected_to prompt_url(@prompt)
    # Reload the prompt by fetching from database
    reloaded_prompt = Prompt.load(@prompt.id)
    assert_equal new_schema, reloaded_prompt.input_schema
  end

  test "should archive prompt" do
    assert_difference(-> { prompts_in_library.count } => 0, -> { PromptIndex.active.where(content_item_id: @prompt.id).count } => -1) do
      delete prompt_url(@prompt)
    end

    assert_redirected_to library_root_url(@library.slug)
  end

  test "should search prompts" do
    get search_prompts_url(format: :json), params: {q: @prompt.name}
    assert_response :success

    json_response = JSON.parse(@response.body)
    assert json_response.key?("prompts")
    assert_kind_of Array, json_response["prompts"]
  end

  test "should return empty array when no prompts match search" do
    get search_prompts_url(format: :json), params: {q: "nonexistent prompt title"}
    assert_response :success

    json_response = JSON.parse(@response.body)
    assert_equal [], json_response["prompts"]
  end

  # --- Prompt Skill Requirements ---
  # A required skill is a ContentRequirement whose requirement is the skill's Folder.

  test "should create prompt with skill requirements" do
    skill = @skill_a

    assert_difference -> { ContentRequirement.skills.count }, 1 do
      post prompts_url, params: {
        prompt: {
          name: "Prompt With Skills",
          body: "Test body",
          input_schema: "{}",
          output_schema: "{}",
          skill_requirement_ids: [skill.id].to_json
        }
      }
    end

    assert_response :redirect
    created_item = prompts_in_library.find_by(name: "Prompt With Skills.md")
    assert_not_nil created_item
    assert_equal [skill.id], created_item.required_skills.pluck(:id)
  end

  test "a prompt that requires a skill downloads with it" do
    skills = [@skill_a.id].to_json
    post prompts_url, params: {prompt: {name: "Bundled", body: "Use the skill.", skill_requirement_ids: skills}}
    prompt = Prompt.load(prompts_in_library.find_by!(name: "Bundled.md").id)

    get prompt_url(prompt)
    bundle_url = library_item_path(@library.slug, prompt.path, mode: :download, bundle: 1)
    assert_select "a[href=?]", bundle_url, text: "Download with skills"

    get bundle_url
    assert_equal "application/zip", response.media_type
    names = []
    Zip::File.open_buffer(response.body) { |zip| zip.each { names << it.name } }
    assert_includes names, "Bundled.md"
    assert_includes names, "data-analysis/SKILL.md"
  end

  test "a prompt that requires no skill offers no download with skills" do
    post prompts_url, params: {prompt: {name: "Alone", body: "No skills.", skill_requirement_ids: "[]"}}
    prompt = Prompt.load(prompts_in_library.find_by!(name: "Alone.md").id)

    get prompt_url(prompt)
    assert_response :success
    assert_select "a", text: "Download with skills", count: 0
  end

  test "should update prompt skill requirements" do
    skill_a = @skill_a
    skill_b = @skill_b

    # Start with the requirements it was made with (both skills)
    existing_ids = @prompt.item.required_skills.pluck(:id)
    assert_includes existing_ids, skill_a.id
    assert_includes existing_ids, skill_b.id

    # Replace with only one skill
    patch prompt_url(@prompt), params: {
      prompt: {
        name: @prompt.name,
        skill_requirement_ids: [skill_b.id].to_json
      }
    }

    assert_redirected_to prompt_url(@prompt)
    @prompt.item.reload
    assert_equal [skill_b.id], @prompt.item.required_skills.pluck(:id)
  end

  test "should clear skill requirements when empty array provided" do
    assert_equal 2, @prompt.item.required_skills.count

    patch prompt_url(@prompt), params: {
      prompt: {
        name: @prompt.name,
        skill_requirement_ids: "[]"
      }
    }

    assert_redirected_to prompt_url(@prompt)
    @prompt.item.reload
    assert_empty @prompt.item.required_skills
  end

  test "should not duplicate skill requirements" do
    skill_a = @skill_a
    skill_b = @skill_b

    # Already has both requirements
    assert_no_difference -> { ContentRequirement.skills.count } do
      patch prompt_url(@prompt), params: {
        prompt: {
          name: @prompt.name,
          skill_requirement_ids: [skill_a.id, skill_b.id].to_json
        }
      }
    end
  end

  test "show JSON includes required_skills" do
    get prompt_url(@prompt), headers: {"Accept" => "application/json"}
    assert_response :success

    json = JSON.parse(@response.body)
    assert json.key?("required_skills")
    assert_kind_of Array, json["required_skills"]
    assert_equal 2, json["required_skills"].length
    names = json["required_skills"].map { |s| s["name"] }
    assert_includes names, "data-analysis"
    assert_includes names, "github-search"
  end

  # ── Moving (ContentMoving) ────────────────────────────────────────────────

  test "move relocates the prompt into the chosen folder" do
    folder = @tasks

    patch library_item_url(@library.slug, @prompt.path, mode: "move"),
      params: {folder_id: folder.id}, as: :turbo_stream

    assert_response :success
    assert_includes response.body, "Prompt moved"
    assert_equal folder.id, @prompt.item.reload.folder_id
  end

  # ── Frontmatter and the declaration ───────────────────────────────────────

  # What a host reports of the integrations is its own: a host with none
  # reads past them.
  def uploaded_with_declaration(crlf: false)
    declaration = {"version" => 1, "integrations" => [integration_reference],
                   "skills" => [{"path" => "../../Skills/humanizer/SKILL.md"}]}.to_json
    text = "---\nowner: Ops\nmetadata:\n  #{RequirementsDeclaration::KEY}: '#{declaration}'\n---\n\nSummarize {{input}}\n"
    text = text.gsub("\n", "\r\n") if crlf
    post upload_prompts_url, params: {files: [md_upload("Declared.md", text)]}
    Prompt.new(ContentItem.find_by!(library: @library, name: "Declared.md"))
  end

  test "an uploaded prompt's frontmatter is split off, CRLF included" do
    prompt = uploaded_with_declaration(crlf: true)

    assert_equal "Summarize {{input}}\n", prompt.body
    assert_equal "Ops", prompt.payload.dig("user_frontmatter", "owner")
  end

  test "the editor shows the body alone, the pickers the declaration, and Added frontmatter the rest" do
    prompt = uploaded_with_declaration

    get edit_prompt_url(prompt)

    assert_response :success
    assert_select "textarea", text: /Summarize/ do |areas|
      areas.each { |area| assert_no_match(/owner:|#{Regexp.escape(RequirementsDeclaration::KEY)}/, area.text) }
    end
    assert_select "li", text: /Ignored\s+\.\.\/\.\.\/Skills\/humanizer\/SKILL\.md\s+Not allowed, reference to a file outside this library/

    get prompt_url(prompt)
    assert_select "pre", text: /owner: Ops/
    assert_select "pre", text: /#{Regexp.escape(RequirementsDeclaration::KEY)}/, count: 0
  end

  test "saving from the editor keeps the frontmatter" do
    prompt = uploaded_with_declaration

    patch prompt_url(prompt), params: {prompt: {name: prompt.name, body: "Summarize it all"}}

    stored = Prompt.load(prompt.id).payload
    assert_equal "Summarize it all", stored["body"].chomp
    assert_equal "Ops", stored.dig("user_frontmatter", "owner")
    assert_includes RequirementsDeclaration.from_frontmatter(stored["user_frontmatter"]).integrations, integration_reference
  end

  test "a block still in an old body moves out on save, and is not lost" do
    body = "---\nowner: Ops\n---\nOld body"
    item = create_prompt!(library: @library, name: "Old.md", user: @admin, body: body).item
    prompt = Prompt.new(item)

    get edit_prompt_url(prompt)
    assert_select "textarea", text: /owner:/, count: 0

    patch prompt_url(prompt), params: {prompt: {name: prompt.name, body: "Old body"}}

    stored = Prompt.load(prompt.id).payload
    assert_equal "Old body", stored["body"].chomp
    assert_equal({"owner" => "Ops"}, stored["user_frontmatter"])
  end

  test "a body-only save of a prompt with an unreadable declaration saves, and leaves it as written" do
    PromptManager.update!(item_id: @prompt.id, user: @admin,
      user_frontmatter: {"metadata" => {RequirementsDeclaration::KEY => "{\"version\": 3}"}})
    shown = @prompt.item.content_requirements.skills.resolved.pluck(:requirement_id)

    patch prompt_url(@prompt), params: {prompt: {name: @prompt.name, body: "New body", skill_requirement_ids: shown.to_json}}

    assert_redirected_to prompt_url(@prompt)
    stored = Prompt.load(@prompt.id).payload
    assert_equal "New body", stored["body"].chomp
    assert_equal "{\"version\": 3}", stored.dig("user_frontmatter", "metadata", RequirementsDeclaration::KEY)
  end

  test "removing a flagged requirement takes it out of the file" do
    prompt = uploaded_with_declaration
    keys = RequirementsProjector.read(prompt.item).issues.map(&:key)

    patch prompt_url(prompt), params: {prompt: {name: prompt.name, remove_requirements: keys}}

    declaration = RequirementsDeclaration.from_frontmatter(RequirementsProjector.frontmatter_of(prompt.item.reload))
    assert declaration.valid?
    assert_equal [integration_reference], declaration.integrations
    assert_empty declaration.skill_paths
  end
end
