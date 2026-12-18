# frozen_string_literal: true

# A mirror's settings on its own page (Mirrors::SourceComponent): Sync nightly,
# then whatever a host adds (its extra_settings). Given the nested fields, in
# the page's Edit mode, each is a field saved with the form; without them each
# shows its value and changes nothing, so a setting is always changed the same
# way.
class Mirrors::SettingsComponent < FactorinLibrary::Component
  def initialize(source:, fields:)
    @source = source
    @fields = fields
  end

  attr_reader :source, :fields

  def git_source = source.git_source

  def auto_sync_switch
    title = fields ? t("factorin_library.mirrors.sync_nightly_title", ref: git_source.ref) : t("factorin_library.mirrors.edit_to_change")
    wiring = fields ? {form: fields, field: :auto_sync} : {disabled: true}
    Ui::ToggleSwitchComponent.new(checked: git_source.auto_sync?, label: t("factorin_library.mirrors.sync_nightly"),
      title: title, **wiring)
  end

  def extra = source.extra_settings? ? source.extra_settings.for(fields) : nil
end
