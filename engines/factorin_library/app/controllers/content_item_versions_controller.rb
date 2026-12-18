# frozen_string_literal: true

# An item's versions: its history a page at a time, one compared with the
# one before it, and one rolled back to.
class ContentItemVersionsController < FactorinLibrary::ApplicationController
  include ContentItemControl
  include ContentAccessControl
  include LibraryPaths

  before_action :set_content_item_facade
  # Version history goes with reading (ContentAccess#histories?): whoever
  # reads the item reads its diffs, a custom member through a grant included,
  # and anyone who cannot read it gets the 404 a missing item gets.
  before_action -> { require_histories(@content_item_facade) }, if: -> { @content_item_facade && !performed? }
  # Both actions answer for the one item (GrantScoped). A rollback is a write
  # to it, asked here of whoever's library role does not write and again by
  # the restorer (RoleGuard).
  grant_scoped_reads :index, :diff
  grant_scoped_writes :rollback

  # GET /:library_slug/<item path>?mode=history&before=N, handed over by
  # LibraryController with the item's id — a page of the history tab, drawn
  # into its frame.
  def index
    render Versions::ContentHistoryComponent.new(
      content_item: @content_item_facade.item, before: params[:before].presence,
      editable: ContentAccess.for(current_user, @content_item_facade).editable?
    ), layout: false
  end

  # GET /:library_slug/content_items/:content_item_id/versions/:version_number/diff
  #
  # What the version changed from the one before it, as stored. With ?since=N
  # it is what changed between version N and this one, however many versions
  # lie between: what a person whose save was refused reads
  # (ContentItems::StaleNoticeComponent).
  def diff
    versions = @content_item_facade.item.content_versions
    version = versions.find_by!(version_number: params[:version_number])
    diff = if params[:since].present?
      ContentVersionDiffBuilder.call(
        previous_version: versions.find_by!(version_number: params[:since]), current_version: version
      )
    else
      version.diff
    end
    render json: {diff: diff}
  rescue FactorinLibrary::Storage::DownloadError => e
    # Two stored attachment versions are compared from their bytes, which the
    # store may not hand over. No diff then, and a line saying why: the page
    # that asked keeps what the person typed either way.
    Rails.logger.warn("Diff unavailable for #{@content_item_facade.item.id}: #{e.message}")
    render json: {diff: nil, unavailable: t("factorin_library.flash.content_item_versions.diff_unavailable")}
  end

  # POST /:library_slug/content_items/:content_item_id/versions/:version_number/rollback
  def rollback
    content_item = @content_item_facade.item

    # A closed library is refused here; a mirror and the role on the item are
    # the restorer's to refuse (ContentItemRestorer, RoleGuard), and only
    # someone who reads the item reaches this action (require_histories).
    if content_item.library.read_only?
      redirect_to redirect_target, alert: t("factorin_library.flash.content_item_versions.rollback_refused")
      return
    end

    target_version_number = params[:version_number].to_i

    ContentItemRestorer.call(
      content_item: content_item,
      target_version_number: target_version_number,
      user: current_user
    )

    notice = t("factorin_library.flash.content_item_versions.rolled_back", version: target_version_number)
    redirect_to redirect_target, notice: notice
  rescue ContentItemRestorer::RollbackError => e
    redirect_to redirect_target, alert: e.message
  rescue => e
    Rails.logger.error("Rollback failed: #{e.class}: #{e.message}")
    redirect_to redirect_target, alert: t("factorin_library.flash.content_item_versions.rollback_failed", message: e.message)
  end

  private

  # The item is loaded under its kind's name, not this controller's.
  def grant_write_target = @content_item_facade

  # One target: the item's own page. Everything reachable here is a content
  # item.
  def redirect_target
    content_item_show_path(@content_item_facade)
  end
end
