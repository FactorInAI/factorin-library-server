# frozen_string_literal: true

class Requirements::SkillPickerComponent < FactorinLibrary::Component
  SIZES = %i[sm md].freeze

  def initialize(skill_indexes:, readonly: false, size: :md, search_url: nil, field_name: nil)
    @skill_indexes = Array(skill_indexes)
    @readonly = readonly
    @size = size
    @search_url = search_url
    @field_name = field_name
  end

  attr_reader :skill_indexes, :readonly, :size, :search_url, :field_name

  def skill_ids_json
    skill_indexes.map(&:folder_id).to_json
  end

  # The library's pill (Ui::ChipComponent), which a host's chips beside it
  # share too, so a section of required skills next to one of anything else
  # reads as one family.
  def chip_classes
    Ui::ChipComponent.container_classes(tone: :info, size: size, removable: !readonly)
  end

  # "×" button styling, the pill's own.
  def remove_classes
    Ui::ChipComponent.remove_classes
  end
end
