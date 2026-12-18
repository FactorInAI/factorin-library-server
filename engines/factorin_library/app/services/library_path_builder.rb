# frozen_string_literal: true

# The page path of a library node, built from an explicit library rather than
# from a request — so a background job can build one too.
#
# The address is the library's slug followed by the node's own path,
# /:library_slug/*path, which a host draws as the route of a library page.
# Built here by the same escaping a Rails route applies to those two segments
# (the slug as one segment, the path as a glob that keeps its slashes) and the
# same query string, so the path is the one a host's route helper would
# answer, in a host that draws no routes as much as in one that does.
class LibraryPathBuilder
  def self.page_path(node, library:, mode: nil, **params)
    new.page_path(node, library: library, mode: mode, **params)
  end

  # The library slug followed by the node's own path, with no branch on kind
  # because the kind is not part of the address.
  #
  # `node` is anything that knows its path — a content item, a facade, a folder
  # — or the path itself, for the caller that assembled one (a file inside a
  # skill is the skill's path plus the file's). `library` is a Library or its
  # slug, since half the callers hold one and half the other. nil for either
  # missing, because a thing with no path has no page.
  #
  # `params` become the query string, keys sorted, and `anchor:` the fragment,
  # as a route helper takes them.
  def page_path(node, library:, mode: nil, **params)
    path = if node.is_a?(String)
      node
    elsif node.respond_to?(:path)
      node.path
    end
    return nil if path.blank?

    slug = library.respond_to?(:slug) ? library.slug : library.to_s
    return nil if slug.blank?

    params = (mode ? {mode: mode} : {}).merge(params)
    anchor = params.delete(:anchor)
    address = "/#{escape.escape_segment(slug)}/#{escape.escape_path(path)}"
    query = params.reject { |_, value| value.to_param.nil? }.to_query
    address << "?#{query}" unless query.empty?
    address << "##{escape.escape_fragment(anchor.to_param)}" unless anchor.nil?
    address
  end

  private

  # Rails' own route escaping (ActionDispatch::Journey), the one a route
  # helper applies.
  def escape = ActionDispatch::Journey::Router::Utils
end
