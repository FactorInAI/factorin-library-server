class Ui::PageHeaderComponent < FactorinLibrary::Component
  renders_one :prefix
  renders_one :suffix
  renders_one :actions

  # A line ABOVE the title, for what the title is an instance of: a version's
  # header says "Changes to Acme by:" and then names the version. Rare, and
  # deliberately small and italic so it reads as a label on the title rather
  # than as a heading of its own.
  renders_one :prehead

  # A line under the title, for the context the title cannot carry: what kind
  # of thing this is, how big it is, and the marks and links that describe it
  # ("Attachment • 14.2 MB • [download]"; a version's source and status).
  # Inline content only — badges, links, separators — laid out as a wrapping
  # row so the pieces space themselves.
  #
  # The two slots also change the header's height, which is the point of them
  # being slots rather than a caller's own markup. A one-line header is a fixed
  # 64px row; a header with either is a block on its own rhythm, and because
  # every page with such a line renders through here, moving between them does
  # not shift everything below the header.
  renders_one :subhead

  # parent — the breadcrumb, when the page is one of a kind that has a home:
  # {label:, path:}, drawn inside the h1 as "Library / Notes" with the parent
  # linked and the title plain. One segment, because that is all any page here
  # has to say; a deeper path is the file path bar's job.
  def initialize(title:, parent: nil)
    @title = title
    @parent = parent
  end

  attr_reader :parent

  def stacked? = prehead? || subhead?

  # The fixed row only applies to a one-line header. A stacked one sizes
  # itself and `py-4` gives it the same top and bottom on every page.
  #
  # Below `sm` the actions drop under the title block instead of sharing the
  # row: three buttons beside an 80px mark and a title on a phone would leave
  # the title a 60px column, wrapping one word per line.
  def container_classes
    if stacked?
      "flex flex-col gap-4 py-4 sm:flex-row sm:items-start sm:justify-between"
    else
      "flex flex-wrap items-center justify-between gap-x-4 gap-y-2 min-h-16"
    end
  end
end
