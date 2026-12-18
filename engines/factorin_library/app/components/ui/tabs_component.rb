# frozen_string_literal: true

# The one tab strip. Every row of tabs is drawn by this: a settings section's
# pages, and the bar under a note, prompt, skill or folder.
#
# A tab is a link when it has an `href` and a button when it has none, so the
# same strip serves pages that navigate and pages whose Stimulus controller
# swaps panels. Either way the current tab is the one with `data-active`:
# the server sets it for a link, and the tab controllers set and clear it on
# the tab they show, so one set of classes draws the current tab whoever
# chose it.
#
# A tab may carry a count — how many of the thing are behind it — and a kind
# badge. The count is drawn in the tab, never again as a subhead under it: a
# tab named "Notes" over a heading named "Notes" says one thing twice.
#
# The strip's bottom rule is an inset shadow rather than a border, so the
# current tab's underline lies over it without a negative margin. A negative
# margin inside `overflow-x-auto` is one pixel of vertical overflow, and that
# pixel draws a vertical scrollbar beside every strip.
class Ui::TabsComponent < FactorinLibrary::Component
  class Tab < FactorinLibrary::Component
    CLASSES = "inline-flex items-center gap-1.5 h-full px-1 border-b-2 border-transparent " \
      "text-label-md font-medium whitespace-nowrap no-underline text-muted-foreground " \
      "hover:text-foreground hover:border-border focus:outline-hidden " \
      "data-[active=true]:border-foreground data-[active=true]:text-foreground"

    # label   — the tab's name
    # href    — a link when given, a button when nil
    # current — whether the tab names where the request is (a link's tabs)
    # count   — Ui::CountBadgeComponent beside the label; absent at zero
    # badge   — Ui::KindBadgeComponent beside the label, in `badge_tone`
    # data    — the tab's own data attributes (Stimulus targets and actions)
    def initialize(label:, href: nil, current: false, count: nil, badge: nil, badge_tone: :kind, data: {})
      @label = label
      @href = href
      @current = current
      @count = count
      @badge = badge
      @badge_tone = badge_tone
      @data = data
    end

    attr_reader :label, :badge

    def call
      body = safe_join([
        label.to_s,
        (render(Ui::CountBadgeComponent.new(count: @count)) if @count),
        (render(Ui::KindBadgeComponent.new(label: badge, tone: @badge_tone)) if badge.present?)
      ].compact)
      data = @current ? @data.merge(active: "true") : @data

      if @href
        link_to body, @href, class: CLASSES, data: data, aria: {current: ("page" if @current)}
      else
        tag.button body, type: "button", class: CLASSES, data: data
      end
    end
  end

  renders_many :tabs, Tab

  # label  — the strip's accessible name
  # spacer — the index of the first tab pushed to the strip's right-hand end
  # class  — the strip's own extra classes (its padding, its margin)
  # data   — the strip's own data attributes
  def initialize(label: I18n.t("factorin_library.ui.tabs.label"), spacer: nil, class: nil, data: {})
    @label = label
    @spacer = spacer
    @extra_class = binding.local_variable_get(:class)
    @data = data
  end

  def call
    tag.nav(aria: {label: @label}, data: @data,
      class: class_names("flex items-stretch gap-x-6 h-10 overflow-x-auto overflow-y-hidden shadow-[inset_0_-1px_0_var(--color-border)]", @extra_class)) do
      safe_join(tabs.each_with_index.map { |tab, i| safe_join([(tag.div(class: "flex-1") if i == @spacer), tab].compact) })
    end
  end
end
