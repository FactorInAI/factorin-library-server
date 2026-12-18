# frozen_string_literal: true

# The tab bar on the page of anything the library holds — a note, a prompt, an
# attachment, a skill, a plain folder. A note and a folder are different
# things to edit and the same thing to keep, so the bar reads the same on all
# of them and only the first tab differs: what the page *is* on the left, and
# what it *records* on the right, the gap between them saying they are two
# different questions.
#
#   main     the page itself, the first tab, named by main_label
#   history  Version history, where the viewer reads the record's history
#
# A host adds tabs of its own: `leading_tabs` after the main tab, and
# `trailing_tabs` after Version history, each a label (with an optional badge)
# and its panel, from a module prepended through the :pages_tabs_component
# load hook, reading #item, #user and #access.
#
# With nothing but the main tab, there is no bar: the page is drawn alone.
class Pages::TabsComponent < FactorinLibrary::Component
  # One tab and its panel. A badge says what the tab costs rather than what it
  # does, so it is a separate field: the mobile picker renders the word
  # without it, where markup would only arrive as a second word stuck to the
  # first.
  class Tab < FactorinLibrary::Component
    def initialize(label:, badge: nil, badge_tone: :kind)
      @label = label
      @badge = badge
      @badge_tone = badge_tone
    end

    attr_reader :label, :badge, :badge_tone

    def call = content
  end

  renders_one :main
  renders_one :history
  renders_many :leading_tabs, Tab
  renders_many :trailing_tabs, Tab

  # item: what the page is about, a ContentItem or a Folder.
  # access: the viewer's ContentAccess on it, where the page asked.
  def initialize(item:, main_label:, storage_key: nil, user: nil, access: nil)
    @item = item
    @main_label = main_label
    @storage_key = storage_key
    @user = user
    @access = access
  end

  attr_reader :item, :user, :access, :storage_key, :main_label

  # Every tab in order, as [label, badge, badge_tone, panel, wrap]: wrap
  # says the panel scrolls in a pane of its own, which the main panel brings
  # itself.
  def entries
    @entries ||= [
      [main_label, nil, nil, main, false],
      *leading_tabs.map { |tab| [tab.label, tab.badge, tab.badge_tone, tab, true] },
      *([[I18n.t("factorin_library.pages.tabs.version_history"), nil, nil, history, true]] if history?),
      *trailing_tabs.map { |tab| [tab.label, tab.badge, tab.badge_tone, tab, true] }
    ]
  end

  # Where the right-hand group starts: after the main tab and the host's
  # leading tabs.
  def spacer_index = 1 + leading_tabs.size

  def bar? = entries.size > 1

  ActiveSupport.run_load_hooks(:pages_tabs_component, self)
end
