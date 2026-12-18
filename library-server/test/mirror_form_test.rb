require "test_helper"

# A mirror made on this server's pages is cloned with the server's own token
# (FactorinLibrary.config.git_token), and never sends anyone to connect
# GitHub here: with GH_TOKEN set, nothing fills the form's credential_field,
# so the form says the token is used; without it, the form says only a public
# repository mirrors, in the hosted edition's ad first on the form (CloudAds,
# private_mirrors), or plainly with the ads off.
class MirrorFormTest < ActionDispatch::IntegrationTest
  setup do
    admin = create_user!("mirrorer")
    @library = create_library!(name: "Mirrors", owner: admin)
    sign_in admin
  end

  test "with a token, the new mirror's form says the server's token is used" do
    get_form("GH_TOKEN" => "ghp_test")

    assert_response :success
    assert_select "input[name='folder[git_source_attributes][source_url]']"
    assert_select "input[name*='git_host_credential_id']", count: 0
    assert_includes response.body, "its own GitHub token"
    assert_no_match(/Connect GitHub/, response.body)
  end

  test "without one, it says only public repositories mirror here" do
    get_form("GH_TOKEN" => nil)

    assert_select "input[name='folder[git_source_attributes][source_url]']"
    assert_select "aside[data-cloud-ad='private_mirrors']"
    assert_not_includes response.body, "its own GitHub token"
  end

  test "with the ads off, it still says so" do
    get_form("GH_TOKEN" => nil, "HIDE_FACTORIN_CLOUD_ADS" => "1")

    assert_select "aside[data-cloud-ad]", count: 0
    assert_includes response.body, "mirrors public repositories only"
    assert_not_includes response.body, "its own GitHub token"
  end

  private

  def get_form(env)
    saved = env.keys.index_with { ENV[it] }
    env.each { |key, value| ENV[key] = value }
    get library_new_folder_path(@library.slug, form: :mirror)
  ensure
    saved.each { |key, value| ENV[key] = value }
  end
end
