# frozen_string_literal: true

# The library's own page, at /:library_slug: its name and what happened in it
# lately (LibraryActivity). What is in it is the tree's to show. Beside it,
# the library searched and the library drawn as one picture (#visualize).
#
# One page for every member. A role that reaches the whole library sees all
# of its activity; a custom member sees what their grants let them open
# (ReachableLibraries), the same scope the tree reads.
#
# A host that serves a library root without a slug in the URL answers for a
# request that names no library (#no_library), through the
# :library_root_controller load hook; the engine's answer is a 404.
class LibraryRootController < FactorinLibrary::ApplicationController
  # The named calls a host answers, doing what the library does by default.
  # In a module of their own, so a host's module included after it wins.
  module HostCalls
    private

    # A request naming no library, where the person reaches none yet.
    def no_library = render_not_found
  end

  include ContentAccessControl
  include LibraryPaths
  include HostCalls

  grant_scoped_reads :show, :activity, :search

  def show
    # A slug in the URL is the authority for which library this is: one that
    # names nothing this person reaches is a 404, never another library's page.
    return render_not_found if library_slug_present? && current_library.nil?
    return no_library if current_library.nil?
    return render_not_found unless current_library_reachable?

    @activity = LibraryActivity.for(current_user, current_library).page
    @admin = !!current_membership&.library_role&.manages?
  end

  # GET /:library_slug?mode=activity&before=T, handed over by
  # LibraryController: a page of the library's activity, drawn into its frame,
  # older than the time given or the newest.
  def activity
    return render_not_found unless current_library && current_library_reachable?

    before = activity_before
    return render_not_found if before.nil? && params[:before].present?

    page = LibraryActivity.for(current_user, current_library).page(before: before)
    render Activity::FeedComponent.new(library: current_library, page: page, before: before), layout: false
  end

  # GET /:library_slug?mode=search&q=…&kind=…, handed over by
  # LibraryController: the library searched as factorin_search searches it,
  # ranked, a kind narrowing it, and with a kind and no words every file of
  # that kind by name. A custom member searches what their grants reach.
  def search
    return render_not_found unless current_library && current_library_reachable?

    @query = params[:q].to_s.strip
    @kind = params[:kind].presence_in(LibrarySearch::PageComponent::KINDS)
    reachable = ReachableLibraries.for(current_user)
    granted = !reachable.whole?(current_library)
    items = reachable.content_items.where(library_id: current_library.id) if granted
    folders = reachable.folders.where(library_id: current_library.id) if granted
    @results = LibrarySearcher.new(library: current_library, query: @query, kinds: @kind, items: items, folders: folders).call
  end

  # GET /:library_slug?mode=visualize, handed over by LibraryController: the
  # library drawn as one picture (LibraryPlate) with its stats, to download
  # and post. It pictures the whole library, so it is a page for a member
  # whose role reaches all of it, and a 404 for anyone else, as any page
  # outside a grant is.
  def visualize
    return render_not_found unless current_library_reachable? && current_library_whole?

    @plate = LibraryPlate.for(current_library)
    @stats = LibraryStats.for(current_library)
  end

  private

  # The time the activity asked for ends before, nil for none or for one no
  # page was ever addressed by.
  def activity_before
    Time.iso8601(params[:before].to_s)
  rescue ArgumentError
    nil
  end

  ActiveSupport.run_load_hooks(:library_root_controller, self)
end
