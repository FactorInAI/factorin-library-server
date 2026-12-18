# frozen_string_literal: true

require "test_helper"

module Pages
  # Every Convert lives in one menu (Pages::OptionsMenuComponent), and what it
  # offers follows from where the file sits. These are the rules, stated once.
  class ConvertOptionsTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Converting", owner: @owner)
      @tasks = create_folder!(library: @library, name: "tasks")
      @skill = create_skill!(library: @library, name: "data-analysis", user: @owner)
      @scripts = create_folder!(library: @library, name: "scripts", parent: @skill)
    end

    def labels_for(facade, kind: facade.item.kind.to_sym)
      Pages::OptionsMenuComponent.new(facade: facade, kind: kind, update_url: "/x").convert_options.map { |o| o[:label] }
    end

    def labels_for_skill(skill) = labels_for(skill, kind: :skill)

    def labels_for_folder(folder) = labels_for(folder, kind: :folder)

    def note_at(folder, name: "Thing.md", body: "x")
      create_note!(library: @library, name: name, user: @owner, body: body, folder: folder)
    end

    # -- The note / prompt swap ----------------------------------------------

    test "a note outside a skill offers Prompt" do
      assert_equal ["Convert to prompt"], labels_for(note_at(@tasks))
    end

    test "a prompt offers Note" do
      prompt = create_prompt!(library: @library, name: "P.md", user: @owner, body: "x")

      assert_equal ["Convert to note"], labels_for(prompt)
    end

    # A note in a skill is the skill's file, not a prompt in waiting.
    test "a note inside a skill offers no prompt swap" do
      note = note_at(@scripts, name: "guide.md")

      assert_empty labels_for(note).grep(/Prompt/)
    end

    # -- Folder <-> skill, from the folder -----------------------------------
    #
    # What a folder is, is the folder's business. Neither direction hangs off
    # SKILL.md, which would make the manifest two things at once — a file in
    # the skill, and the control for whether the skill existed. Turning a
    # skill back is asked here, on the skill's own page; turning a folder into
    # one is asked on the folder's page, which is the same page for a skill
    # and the only page for anything else.

    test "a skill offers Folder, turning itself back" do
      assert_equal ["Convert to folder"], labels_for_skill(Skill.facade_from(@skill))
    end

    test "a folder holding a manifest offers Skill" do
      note_at(@tasks, name: "SKILL.md", body: "---\nname: tasks\ndescription: d\n---\n")

      assert_equal ["Convert to skill"], labels_for_folder(@tasks.reload)
    end

    # No row and no explanation. A folder that cannot become a skill says so by
    # not offering it; the reason is not worth a paragraph in a dropdown.
    test "a folder with no manifest offers nothing, and says nothing about it" do
      assert_empty labels_for_folder(@tasks)
    end

    test "a folder inside a skill is not offered it either" do
      assert_empty labels_for_folder(@scripts)
    end

    test "a SKILL.md inside a skill offers no folder conversion of its own" do
      manifest = @skill.content_items.find_by(name: "SKILL.md")
      assert manifest, "the skill has a manifest"

      assert_empty labels_for(Note.facade_from(manifest)).grep(/Skill|Folder/)
    end

    test "a SKILL.md in an ordinary folder offers none either" do
      manifest = note_at(@tasks, name: "SKILL.md")

      assert_empty labels_for(manifest).grep(/Skill|Folder/)
    end

    # -- Nothing to reread ----------------------------------------------------

    test "an attachment offers no conversion" do
      attachment = create_attachment!(library: @library, name: "diagram.png", user: @owner)

      assert_empty labels_for(attachment)
    end
  end
end
