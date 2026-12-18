# Every mention of the hosted edition this server makes, in one place: whether
# any shows at all, where each shows, what it says and where it links. Its
# words are this server's locale (config/locales/en.yml, `cloud_ads`), so a
# self-hoster rewords or translates them there; nothing else here names the
# hosted edition, its pricing or its site.
#
# Each ad is where somebody meets what the hosted edition does and this
# server does not, and each links to its pricing:
#
#   document_import  any upload that stored a Word document or a PDF as a
#                    file, from the note, prompt or attachment form or a
#                    folder's upload: there one is imported as a note
#                    (a toast, CloudAdUploads)
#   note_form        under the note form's drop zone, the same before the
#                    upload (CloudAdNotesController)
#   mirror_write     above a mirror's name: a mirror is read-only here, and
#                    there a change made to it is saved to GitHub
#                    (CloudAdFoldersPageComponent; its settings show "Save
#                    changes to GitHub" off, CloudAdMirrorsSourceComponent)
#   prompt_run       above a prompt's name: there an agent runs it in the
#                    background (CloudAdContentItemsPageComponent)
#   integrations     above a skill's name: there an agent calls the APIs and
#                    accounts a skill requires (CloudAdFoldersPageComponent)
#   chatgpt          on Access tokens: ChatGPT connects by signing in, which
#                    this server's tokens do not offer, and there it does
#   team_usage       on People, for an admin: there they see what their
#                    team's agents read and write (CloudAdMembersListComponent)
#   private_mirrors  first on a new mirror's form, with no GH_TOKEN: here only
#                    a public repository mirrors until a token is added (its
#                    help, the README), and there a connected GitHub account
#                    mirrors a private one (CloudAdMirrorsSourceComponent)
#   invitation_email on the invite form, with no SMTP_ADDRESS: here a link is
#                    handed over by hand, and there it is emailed
#                    (CloudAdInvitationsFormComponent)
#   move_library     on a library's settings: its export imports there
#                    (CloudAdLibrarySettingsController)
#   hosting          on Server: there it is run for you
#
# Every ad on a page is drawn by CloudAdComponent. The way there is the same for
# each: the library's export, from its settings, imports into the hosted
# edition with its mirrors added again from GitHub (LibraryImporter), which
# the mirror's ad says.
#
# HIDE_FACTORIN_CLOUD_ADS set to anything truthy silences every ad, read here
# and nowhere else.
class CloudAds
  PRICING_URL = "https://factor.in/pricing/"

  # What the hosted edition imports as a note and this server stores as a file.
  # Kept here because this server cannot read the hosted edition's list.
  IMPORTED_EXTENSIONS = %w[.docx .pdf].freeze

  # The ads drawn on a page, by the place each shows.
  PLACES = %i[note_form mirror_write prompt_run integrations chatgpt team_usage
    private_mirrors invitation_email move_library hosting].freeze

  # One ad on a page: a title, a sentence and its link. An ad whose sentence
  # says how to do it on this server too carries that link as help, a
  # [text, url] pair drawn where its message says %{help}.
  Ad = Data.define(:place, :title, :message, :link_text, :url, :help) do
    def initialize(help: nil, **) = super
  end

  # Where this server's README says how to do what an ad's help names, at
  # the commit running (FactorinLibrary.source_link).
  HELP = {private_mirrors: "mirroring-private-repositories", invitation_email: "sending-email"}.freeze

  class << self
    def shown?(env = ENV)
      value = env["HIDE_FACTORIN_CLOUD_ADS"].to_s.strip
      value.empty? || !ActiveModel::Type::Boolean.new.cast(value)
    end

    def cloud_name = "#{FactorinLibrary::Brand::PRODUCT_NAME} Cloud"

    # Whether a file of this name is one the hosted edition would have imported.
    def imported_there?(filename) = IMPORTED_EXTENSIONS.include?(File.extname(filename.to_s).downcase)

    # The ad for a place on a page (PLACES), or nil when the ads are off.
    def ad(place)
      place = place.to_sym
      raise ArgumentError, "No Cloud ad for #{place.inspect}" unless PLACES.include?(place)
      return nil unless shown?

      help = HELP[place] && [text("#{place}.help"), readme_url(HELP[place])]
      Ad.new(place: place, title: text("#{place}.title"), message: text("#{place}.message", help: "%{help}"),
        link_text: text("#{place}.link"), url: PRICING_URL, help: help)
    end

    # A section of this server's README in its published source.
    def readme_url(anchor)
      source = FactorinLibrary.source_link
      tree = source.include?("/tree/") ? source.sub("/tree/", "/blob/") : "#{source}/blob/main"
      "#{tree}/library-server/README.md##{anchor}"
    end

    # The toast after an upload that stored such files (names), or nil when
    # the ads are off or there were none. A hash-valued flash entry, which
    # the engine draws as a toast of its own with the link as its button.
    def import_ad(names)
      return nil if names.blank? || !shown?

      count = names.size
      {
        title: text("document_import.title", count: count),
        description: text("document_import.message", count: count, names: names.to_sentence),
        dismiss_after: nil,
        link: {text: cloud_name, url: PRICING_URL}
      }
    end

    private

    def text(key, **options) = I18n.t("cloud_ads.#{key}", cloud: cloud_name, **options)
  end
end
