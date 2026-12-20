# frozen_string_literal: true

# The library searched (LibraryRootController#search): the words, the kinds
# to narrow them to, and each file or skill found with the lines that
# matched, a skill's labeled by file. The same search factorin_search runs
# (LibrarySearcher), so a person and an agent asking the same thing get the
# same answers.
class LibrarySearch::PageComponent < FactorinLibrary::Component
  KINDS = LibrarySearcher::KINDS

  # query: the words, "" for none. kind: one of KINDS, or nil for all.
  # results: LibrarySearcher::Result rows, best first.
  def initialize(library:, query:, kind:, results:)
    @library = library
    @query = query
    @kind = kind
    @results = results
  end

  attr_reader :library, :query, :kind, :results

  def asked? = query.present? || kind.present?

  # The searcher stops at its cap, so a full page says there may be more.
  def capped? = results.size >= LibrarySearcher::MAX_RESULTS

  def search_path(**params) = helpers.library_root_path(library.slug, mode: :search, **params.compact_blank)

  # All, then each kind, keeping the words.
  def filters
    [[nil, t("factorin_library.search.all")]] +
      KINDS.map { |each| [each, ContentItem.kind_label(each, plural: true)] }
  end

  def filter_classes(each) = (each == kind) ? Layout::NavItemComponent::CURRENT_CLASSES : Layout::NavItemComponent::CLASSES

  # What a result is: the skill it was found as, or the file.
  def record_of(result) = result.skill || result.content_item

  def icon_for(result)
    return ContentItems::IconComponent.new(filename: result.skill.name, kind: "skill", folder: true) if result.skill?

    item = result.content_item
    ContentItems::IconComponent.new(filename: item.name, kind: item.kind, item: item)
  end

  def page_path(result) = LibraryPathBuilder.page_path(record_of(result), library: library)

  # A line of the body as "12", a frontmatter field as "status:", and in a
  # skill either after its file: "SKILL.md:12", "SKILL.md status:".
  def label_for(match)
    where = match.field ? "#{match.field}:" : match.line_number.to_s
    return where unless match.file

    match.field ? "#{match.file} #{where}" : "#{match.file}:#{where}"
  end
end
