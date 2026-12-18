# Development reloading, checked: run with `bin/rails runner` in an
# environment that reloads code (development). Reloads twice and asserts that
# each reload gives one Library with its host additions installed once, no
# callback declared twice, and the MCP tools registered afresh. Every class a
# host extends through a load hook (a model, a controller, a component) is
# checked for a module installed twice, on the class or its singleton, and
# for the same host modules before and after.
#
#   RAILS_ENV=development bin/rails runner engines/factorin_library/lib/factorin_library/reload_check.rb
#   (cd library-server && bin/rails runner ../engines/factorin_library/lib/factorin_library/reload_check.rb)
abort "library_reload_check: reloading is off in #{Rails.env}" unless Rails.application.config.enable_reloading

# A callback as something comparable across reloads: a method name, where a
# block was written, or a validator's class and attributes.
def describe(callback)
  filter = callback.filter
  shape = case filter
  when Symbol, String then filter
  when Proc then filter.source_location
  else [filter.class.name, filter.try(:attributes)]
  end
  [callback.kind, shape]
end

# The classes and modules that run a load hook, models, controllers and
# components alike, read off the engine's source so a hook added later is
# checked without a change here, and looked up afresh after each reload.
HOOKED = Dir.glob(FactorinLibrary::Engine.root.join("app/**/*.rb").to_s).filter_map do |file|
  Rails.autoloaders.main.cpath_expected_at(file) if File.read(file).match?(/run_load_hooks\(:\w+, self\)/)
end.sort.freeze

def hooked_classes = HOOKED.filter_map { Object.const_get(it) if Object.const_defined?(it) }

# Whether a module is the host's own code: defined under the host's root and
# outside the engine, so neither a gem's nor the core's.
def host_module?(name)
  location = Object.const_source_location(name)&.first
  location&.start_with?("#{Rails.root}/") && !location.start_with?("#{FactorinLibrary::Engine.root}/")
rescue NameError
  false
end

def twice(mod) = mod.ancestors.map(&:name).compact.tally.select { |_, count| count > 1 }

def snapshot
  {
    library: Library.object_id,
    membership: LibraryMembership.object_id,
    ancestors: Library.ancestors.map(&:name).compact.tally.select { |_, count| count > 1 },
    callbacks: %i[create destroy commit save validate].to_h do |kind|
      [kind, Library.send(:"_#{kind}_callbacks").map { describe(it) }]
    end,
    membership_callbacks: %i[create destroy commit update].to_h do |kind|
      [kind, LibraryMembership.send(:"_#{kind}_callbacks").map { describe(it) }]
    end,
    associations: Library.reflect_on_all_associations.map(&:name),
    git_source: [
      GitSource.ancestors.map(&:name).compact.tally.select { |_, count| count > 1 },
      GitSource._validate_callbacks.map { describe(it) },
      GitSource.reflect_on_all_associations.map(&:name)
    ],
    hooked: hooked_classes.to_h { [it.name, [twice(it), twice(it.singleton_class)]] },
    content_item_callbacks: ContentItem._commit_callbacks.map { describe(it) },
    # The MCP tools every endpoint can serve, the host's registered ones
    # included: the same names after a reload, each the class its name
    # now loads (a host re-registers its tools on every reload), and each
    # under the host's base.
    tools: FactorinLibrary::ToolRegistry.every.map(&:tool_name).sort,
    stale_tools: FactorinLibrary::ToolRegistry.every.reject { Object.const_get(it.name).equal?(it) }.map(&:name),
    unparented_tools: FactorinLibrary::ToolRegistry::LIBRARY.reject { it < FactorinLibrary.parent_tool }.map(&:name),
    hosts: hooked_classes.flat_map { |klass| (klass.ancestors + klass.singleton_class.ancestors).map(&:name).compact }
      .reject { HOOKED.include?(it) }.uniq.select { host_module?(it) }
  }
end

failures = []
before = snapshot
2.times do |round|
  Rails.application.reloader.reload!
  after = snapshot
  failures << "round #{round + 1}: Library was not reloaded" if after[:library] == before[:library]
  failures << "round #{round + 1}: a module appears twice: #{after[:ancestors]}" if after[:ancestors].any?
  after[:hooked].each do |name, (on_class, on_singleton)|
    failures << "round #{round + 1}: #{name} has a module twice: #{on_class.merge(on_singleton)}" if on_class.any? || on_singleton.any?
  end
  failures << "round #{round + 1}: a registered tool is a stale class: #{after[:stale_tools]}" if after[:stale_tools].any?
  failures << "round #{round + 1}: a tool is not under the host's base: #{after[:unparented_tools]}" if after[:unparented_tools].any?
  %i[callbacks membership_callbacks associations git_source content_item_callbacks tools hosts].each do |key|
    failures << "round #{round + 1}: #{key} changed across a reload" unless after[key] == before[key]
  end
  before = after
end

if failures.empty?
  puts "library_reload_check: ok (#{Rails.env}, host additions #{before[:hosts].inspect})"
else
  abort "library_reload_check: FAILED\n  #{failures.join("\n  ")}"
end
