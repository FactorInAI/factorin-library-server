# frozen_string_literal: true

class Folders::LicenseFieldComponent < FactorinLibrary::Component
  # SPDX license identifiers (https://spdx.org/licenses). These strings are
  # written verbatim into SKILL.md/note frontmatter `license:` fields, where
  # SPDX is the de facto convention — so a seeded value matches what an upstream
  # sync writes back instead of being rewritten. "None" (cleared) and
  # "Proprietary" are sentinels with no SPDX id; any other value is treated as
  # a free-text custom license.
  LICENSES = [
    "None",
    "MIT",
    "Apache-2.0",
    "GPL-3.0",
    "CC0-1.0",
    "CC-BY-4.0",
    "CC-BY-SA-4.0",
    "Proprietary"
  ].freeze

  DEFAULT_CONTAINER_CLASSES = "px-8 py-4 shrink-0 border-b border-border"

  # value          — the row's OWN license; "None" or blank means it sets none.
  # inherited_from — the folder whose license applies when this row sets none
  #                  (Folder#license_source), or nil. Shown, never submitted:
  #                  the hidden field carries the row's own value, so saving
  #                  an untouched form keeps the row inheriting.
  def initialize(form:, value: "None", readonly: false, inherited_from: nil, container_classes: DEFAULT_CONTAINER_CLASSES)
    @form = form
    @value = value.presence || "None"
    @readonly = readonly
    @inherited_from = inherited_from
    @container_classes = container_classes
  end

  attr_reader :form, :value, :readonly, :inherited_from, :container_classes

  def inherited? = value == "None" && inherited_from.present?

  def inherited_license = inherited_from&.license

  # What a reader sees: the inherited license when the row has none of its own.
  def display_value = inherited? ? inherited_license : value

  def custom?
    value.present? && value != "None" && !LICENSES.include?(value)
  end

  def select_value
    custom? ? "__custom__" : value
  end
end
