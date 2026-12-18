# frozen_string_literal: true

# A styled listbox — drop-in replacement for a native <select>.
#
# Each option hash: { id:, label:, sublabel: nil, emblem: nil, badge: nil, data_attrs: {} }
# - emblem:    a callable returning the component for the option's mark (a
#              brand mark, an emblem of the caller's own). The listbox calls it
#              once per place the mark is drawn (the trigger and the row),
#              since a ViewComponent instance renders once; the caller building
#              options stays plain data.
# - badge:     a word that says why this row stands apart, drawn as a success
#              status badge after the label, on the row and on the trigger when
#              it is picked: "Default" on the choice a form takes unasked,
#              which is why it starts selected.
# data_attrs keys become data-<key> attributes on the <li>; write them hyphenated.
#
# Filtering (opt-in, non-AJAX):
# - searchable:    when true, the panel gets a search box; typing filters the
#                  already-rendered options by case-insensitive substring match on
#                  their label/sublabel. All options stay in the DOM (no AJAX), so
#                  every record remains reachable via search.
# - visible_limit: caps how many matching options are shown at once (keeps a long
#                  list short); the search box lets the user reach the rest.
class Ui::ListboxComponent < FactorinLibrary::Component
  # `value` is what the hidden input submits; it defaults to `id`. They differ
  # when several rows submit the same record, so `id` stays unique per row
  # while `value` carries the id the form expects.
  Option = Struct.new(:id, :value, :label, :sublabel, :emblem, :muted, :badge, :data_attrs) do
    def value = self[:value].presence || id
  end

  # Classes for a "muted" option's label — a placeholder-ish choice (e.g. "No X
  # selected") that should read as absence, not a real value. Gray + italic, so
  # it stands apart from a genuine selection. A hovered row goes bg-muted, where
  # muted-foreground ink loses contrast, so the label steps up to the ordinary
  # foreground there.
  MUTED_LABEL_CLASSES = "italic text-muted-foreground group-hover:text-foreground"

  # `input_data` are extra data-* attributes for the hidden input, so a parent
  # Stimulus controller can claim it as a target (`{form_fields_target:
  # "source"}`) or tag it (`{input_key: "topic"}`) the way it would a native
  # <select>. A nil `name` renders no name attribute, for a listbox whose choice
  # a parent controller reads and submits through a field of its own.
  # `size` is the control rung the trigger is drawn at, and it is the same
  # vocabulary a button and an input use: :md is one control tall, matching
  # `.form-control` and `.btn`; :sm matches `.form-control-sm` and `.btn-sm`.
  # Pick the one the fields beside it are wearing.
  #
  # `id` goes on the trigger, the button a person actually operates, so a
  # <label for> has something to label: the hidden input is not labelable, and
  # a label pointing at it, or at nothing, is what browsers report. It defaults
  # to the id Rails gives a field of the same name (`form.label :source` writes
  # `for="git_source_source"` for `git_source[source]`), so the label a form
  # already has finds the listbox. A name that repeats on a page (`items[]`)
  # gets no default, since an id must not.
  def initialize(name:, selected_id: nil, placeholder: I18n.t("factorin_library.ui.listbox.placeholder"), options: [],
    required: false, errors: [], searchable: false,
    search_placeholder: I18n.t("factorin_library.ui.listbox.search_placeholder"), visible_limit: nil, input_data: {},
    size: :md, id: nil)
    @name = name
    @id = id || self.class.field_id_for(name)
    @size = size
    @input_data = input_data
    @selected_id = selected_id.to_s
    @placeholder = placeholder
    @options = options.map { |o| coerce(o) }
    @required = required
    @errors = Array(errors)
    @searchable = searchable
    @search_placeholder = search_placeholder
    @visible_limit = visible_limit
  end

  # The id Rails' form helpers give a field named `name`, or nil for none.
  def self.field_id_for(name)
    return nil if name.blank? || name.to_s.include?("[]")

    name.to_s.gsub(/\]\[|[^-a-zA-Z0-9:.]/, "_").delete_suffix("_")
  end

  # The trigger's id, and the filter field's beside it. Without a name to
  # derive one from, the filter still needs an id of its own: a field with
  # neither an id nor a name is one browsers report.
  def trigger_id = @id

  def search_id = "#{@id || "listbox-#{object_id}"}-filter"

  attr_reader :name, :placeholder, :options, :errors, :searchable, :search_placeholder, :visible_limit, :input_data, :required

  def selected_option
    @options.find { |o| o.id.to_s == @selected_id }
  end

  def selected?(option)
    option.id.to_s == @selected_id
  end

  def has_errors?
    @errors.any?
  end

  # The height comes from `.listbox-trigger`, not from padding: a listbox is a
  # field and lines up with the fields around it (see forms.css).
  TRIGGER_SIZES = {md: "listbox-trigger", sm: "listbox-trigger-sm"}.freeze

  def trigger_classes
    base = "relative w-full cursor-pointer flex items-center gap-2 rounded-sm " \
           "#{TRIGGER_SIZES[@size&.to_sym] || TRIGGER_SIZES[:md]} " \
           "bg-card pl-3 pr-8 text-left " \
           "text-foreground outline outline-1 -outline-offset-1 " \
           "focus:outline-2 focus:-outline-offset-2 focus:outline-ring sm:text-body-md"
    has_errors? ? "#{base} outline-danger" : "#{base} outline-border"
  end

  # Lowercased haystack an option is matched against while filtering.
  def option_search_text(option)
    [option.label, option.sublabel].compact.join(" ").downcase
  end

  private

  def coerce(o)
    return o if o.is_a?(Option)
    Option.new(
      id: o[:id].to_s,
      value: o[:value]&.to_s,
      label: o[:label],
      sublabel: o[:sublabel],
      emblem: o[:emblem],
      muted: o[:muted] || false,
      badge: o[:badge],
      data_attrs: o[:data_attrs] || {}
    )
  end
end
