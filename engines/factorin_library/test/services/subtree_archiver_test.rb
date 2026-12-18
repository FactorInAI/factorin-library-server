# frozen_string_literal: true

require "test_helper"

# What archiving takes away besides the flag: requirement rows and grants.
class SubtreeArchiverTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Archive", owner: @user)
  end

  test "archiving a required skill leaves the rows requiring it unresolved" do
    skill = create_skill!(library: @library, name: "data-analysis", user: @user)
    row = make_prompt("Analyze.md", skills: ["data-analysis/SKILL.md"]).content_requirements.sole
    assert_equal skill.id, row.requirement_id

    SubtreeArchiver.cleanup!(folder_ids: [skill.id])

    assert_nil row.reload.requirement_id
    assert_equal "data-analysis/SKILL.md", row.reference
  end

  test "archiving a prompt drops its skill and integration requirements" do
    create_skill!(library: @library, name: "data-analysis", user: @user)
    prompt = make_prompt("Analyze.md", skills: ["data-analysis/SKILL.md"], integrations: [integration_reference])
    assert_not_empty prompt.required_skills

    SubtreeArchiver.cleanup!(content_item_ids: [prompt.id])

    assert_empty prompt.required_skills.reload
    assert_empty prompt.content_requirements.reload
  end

  test "archiving a folder drops the grants on it and under it" do
    projects = create_folder!(library: @library, name: "Projects")
    alpha = create_folder!(library: @library, name: "Alpha", parent: projects)
    other = create_folder!(library: @library, name: "Other")
    guest = create_user!("guest")
    grant!(guest, projects)
    grant!(guest, alpha, role: "editor")
    kept = grant!(guest, other)

    FolderManager.archive!(folder_id: projects.id)

    assert_empty LibraryGrant.where(folder_id: [projects.id, alpha.id])
    assert LibraryGrant.exists?(kept.id), "a grant outside the archived subtree stays"
  end

  private

  def make_prompt(name, folder: nil, **declaration)
    create_requiring_prompt!(library: @library, name: name, folder: folder, user: @user, **declaration).item
  end
end
