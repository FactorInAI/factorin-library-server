require "test_helper"
require "net/http"

# What this host is made of, checked rather than assumed: what the shared core
# can reach once everything is loaded, and where the shared code comes from:
# the engine, and nowhere else.
class IsolationTest < ActiveSupport::TestCase
  # Where this server sits inside a larger repository, the classes that
  # repository's own app/ and lib/ define. None of them may be defined here,
  # unless this server or the engine defines a class of the same name. Empty
  # where the server stands alone.
  def self.outer_classes
    outer = File.expand_path("..", Rails.root)
    return [] unless Dir.exist?(File.join(outer, "app")) && File.exist?(File.join(outer, "Gemfile"))

    name = ->(path) { path.split("/").map { |part| part.split("_").map(&:capitalize).join }.join("::") }
    app = Dir.glob(File.join(outer, "app", "*", "**", "*.rb")).map do |path|
      name.call(path.delete_prefix("#{outer}/app/").split("/").drop(1).join("/").delete_suffix(".rb").delete_prefix("concerns/"))
    end
    lib = Dir.glob(File.join(outer, "lib", "*", "**", "*.rb")).map do |path|
      name.call(path.delete_prefix("#{outer}/lib/").delete_suffix(".rb"))
    end
    (app + lib).uniq
  end

  # Current is a name any Rails app may define, as Rails's authentication
  # generator writes it: this one holds the session and nothing else.
  test "Current is this server's own" do
    assert_respond_to Current.instance, :session
    refute_respond_to Current.instance, :account
  end

  # The S3 SDK is the optional s3 group's: a server that keeps attachments on
  # disk bundles none of it, and the disk adapter never loads it.
  test "a server on disk storage has no S3 SDK" do
    skip "this run stores attachments in S3" if FactorinLibrary.storage.is_a?(FactorinLibrary::Storage::S3)

    assert_kind_of FactorinLibrary::Storage::Disk, FactorinLibrary.storage
    refute Object.const_defined?(:Aws, false), "the disk adapter loads no AWS code"
  end

  test "with everything loaded, nothing of an enclosing app's is defined" do
    classes = self.class.outer_classes
    skip "this server stands alone" if classes.empty?

    Rails.application.eager_load!
    own = [FactorinLibrary::Engine.root.to_s, Rails.root.to_s]
    defined = classes.select do |name|
      location = begin
        Object.const_defined?(name) && Object.const_source_location(name)&.first
      rescue NameError
        nil
      end
      location && own.none? { location.start_with?("#{it}/") }
    end
    assert_empty defined
  end

  test "with everything loaded, this host adds only its own pages to the engine" do
    Rails.application.eager_load!

    refute ActiveSupport.instance_variable_get(:@load_hooks)[:library].any?, "this host adds nothing to Library"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:git_source].any?, "this host adds no credential to a git source"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:folder].any?, "this host adds nothing to Folder"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:prompt].any?, "this host adds no settings to Prompt"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:content_version].any?, "this host attributes a version to nothing but its user"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:skill_version].any?, "this host attributes a skill version to nothing but its user"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:library_folder_tree_builder].any?, "this host adds nothing to the tree's nodes"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:content_item_copier].any?, "this host carries nothing onto a copy but the file"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:library_context].any?, "this host keeps the library on the controller alone"
    refute ActiveSupport.instance_variable_get(:@load_hooks)[:read_only_guard].any?, "this host refuses a closed library's writes in the engine's words"
    assert_equal [LibraryServerHeader], Layout::HeaderComponent.ancestors.take_while { it != Layout::HeaderComponent }, "this host adds its own session menu rows to the header, and nothing else"
    assert_equal "ApplicationController", FactorinLibrary.config.parent_controller, "the engine's pages inherit this host's session"
    assert_nil FactorinLibrary.config.resolve_integration, "this host has no integrations"
    assert_nil FactorinLibrary.config.integration_type, "this host has no integrations"
    assert_equal FactorinLibrary::Tool, FactorinLibrary.parent_tool, "the engine's tools have no host base between"
    assert_empty FactorinLibrary::ToolRegistry.registered, "this host serves the library's tools and no others"
  end

  # Every core class is defined where the core lives: in the engine both
  # hosts depend on. Never a copy in this host, and never a file of an
  # enclosing app's.
  test "every shared class comes from the engine" do
    engine_root = FactorinLibrary::Engine.root.to_s
    engine_files = Dir.glob(File.join(engine_root, "app/**/*.rb"))
    refute_empty engine_files

    engine_files.each do |file|
      name = Rails.autoloaders.main.cpath_expected_at(file)
      name.constantize
      assert_equal file, Object.const_source_location(name).first, "#{name} is defined in #{file}"
    end

    %w[Library Folder ContentItem RoleGuard RequirementsProjector Prompt PromptManager PromptIndexer PromptSchemaV1].each do |name|
      assert Object.const_source_location(name).first.start_with?("#{engine_root}/app/"), "#{name} comes from the engine"
    end

    outer_app = File.expand_path("../app", Rails.root)
    refute(ActiveSupport::Dependencies.autoload_paths.any? { |dir| dir.to_s.start_with?("#{outer_app}/") },
      "nothing in an enclosing app's app/ is on this host's autoload paths")
    refute Dir.exist?(File.join(Rails.root, "app/domain")), "the library server keeps no domain code of its own"
  end

  # bin/rails test here runs every engine test (config/boot.rb), so a core
  # class that works in another host and fails here fails a test.
  test "the engine's tests run in this host's suite" do
    engine_tests = Dir.glob(FactorinLibrary::Engine.root.join("test/**/*_test.rb").to_s)
    assert_includes engine_tests, FactorinLibrary::Engine.root.join("test/library_contract_test.rb").to_s

    loaded = $LOADED_FEATURES.map { File.expand_path(it) }
    assert_empty engine_tests.reject { loaded.include?(it) }, "every engine test is loaded by bin/rails test (run the whole suite, not one file)"
  end

  test "a prompt keeps a host's settings it does not read" do
    assert_equal({"default_model_tier" => "fast"}, Prompt.initial_settings(default_model_tier: "fast", default_model_params: nil))
    assert_equal({"default_model_params" => {"temperature" => 0}}, Prompt.setting_updates(default_model_params: {"temperature" => 0}))

    payload = PromptManager.initial_payload_for(item: nil, body: "Hi", default_model_tier: "fast")
    assert_equal "fast", payload["default_model_tier"]
    assert_equal({"default_model_tier" => "smart"}, PromptManager.payload_updates_for(default_model_tier: "smart"))
  end

  test "an outbound connection is refused" do
    assert_raises(NoOutbound::Refused) { Net::HTTP.get(URI("http://example.com/")) }
    assert_raises(NoOutbound::Refused) { Socket.tcp("example.com", 443) }
  end
end
