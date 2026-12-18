# frozen_string_literal: true

module FactorinLibrary
  # What every library page is, whichever controller serves it: the library
  # in context (LibraryContext) and the member's role in it, the actions that
  # answer for one record (GrantScoped), the refusal of a write to a closed
  # library (ReadOnlyGuard), the format and frame plumbing every page is
  # navigated by, and one answer for a refusal: the 404 a stranger gets.
  #
  # The engine's base controller (FactorinLibrary::ApplicationController) is
  # this and nothing more. A host whose own controllers still serve library
  # pages includes it in its base too, which is the same module once: the
  # engine's base inherits from the host's.
  module Controller
    extend ActiveSupport::Concern

    include GrantScoped
    include LibraryContext
    include ReadOnlyGuard
    include ErrorResponding

    included do
      # A write into a mirror, refused. Handled once here rather than in each
      # action because any of them can raise it (create, update, move,
      # convert, delete), and an action with no rescue of its own would
      # answer it as a 500 and the menu item would say nothing.
      rescue_from MirrorReadOnly::Error do |error|
        respond_with_service_error(error, redirect_url: main_app.root_path)
      end

      # A write the actor's role does not reach (RoleGuard), wherever it was
      # asked: the 404 a stranger gets, as for every other refusal here.
      rescue_from RoleGuard::Refused do
        render_not_found
      end

      # Turbo frame requests render without the chrome.
      layout :effective_layout

      # The frame a request was made from, set before the action so a
      # layout reads it: the layout is chosen after the view's assigns are
      # taken, so anything set while choosing it is invisible to it.
      before_action :set_turbo_frame
      before_action :set_navigate_frame

      # Ahead of LibraryContext, which can answer the request itself (a 404
      # for a slug nobody reaches), and a render before the format is
      # settled has no acceptable format to serve: a 406 where the 404
      # belongs. Prepended, so ahead of a host's callbacks too.
      prepend_before_action :set_default_format

      # A write to a closed library, refused once the library is known.
      before_action :refuse_write_when_read_only

      helper_method :page_title, :current_library_member?, :current_library_whole?, :current_library_reachable?
    end

    private

    # The page's title, the one a browser tab and a frame's navigation show,
    # given the view's own (`content_for :title`, which the layout reads and
    # passes, since only the view rendering it can): that, and the product's
    # name. A host answers it in its own words. The view's title arrives
    # already escaped (content_for returns a SafeBuffer), and Array#join hands
    # back a plain String the layout would escape a second time, so the parts
    # are joined with safe_join: "library's" reads as written, not "&amp;#39;".
    def page_title(view_title)
      helpers.safe_join([view_title, FactorinLibrary::Brand::NAME].compact_blank, " | ")
    end

    # Always the format the Accept header asks for, never one from the URL's
    # extension: a file's name ends in .md or .txt, and Rails would read that
    # as the format and answer a form's Turbo submission as plain text. Set
    # once here, it resets params[:format] and request.formats too.
    def set_default_format
      return if turbo_stream_request?

      request.format = request.headers["Accept"]&.include?("application/json") ? :json : :html
    end

    def turbo_stream_request?
      request.headers["Accept"]&.include?("text/vnd.turbo-stream.html")
    end

    def set_turbo_frame
      @turbo_frame = request.headers["Turbo-Frame"].presence
    end

    # Three frame ideas run through viewing and editing a file:
    #   navigate_frame    — the outer context from params[:navigate_frame], where
    #                       #navigate_or_redirect sends a page after a write
    #                       (or the whole page, when there is none);
    #   host_frame        — the frame the view was loaded into, from the
    #                       Turbo-Frame header, which a form's Cancel goes back to;
    #   link_target_frame — the pane a file's preview loads into, set by the
    #                       file browser and never a URL parameter.
    def set_navigate_frame
      @navigate_frame = params[:navigate_frame].presence
    end

    def effective_layout
      @turbo_frame ? "factorin_library/turbo_frame" : "factorin_library/application"
    end

    # The person's membership of the library in context.
    def current_membership
      return unless current_library && current_user

      @current_membership ||= current_library.library_memberships.find_by(user: current_user)
    end

    # Administering is the library's admin rung, and anybody below it gets
    # the 404 a stranger gets.
    def ensure_can_administer = ensure_library_admin

    def ensure_library_admin
      render_not_found unless current_membership&.library_role&.manages?
    end

    # Whether the signed-in person is a member of the library being viewed,
    # at any rung. What they reach inside it is their role's answer
    # (#current_library_whole?).
    def current_library_member? = current_membership.present?

    # Whether the member's library role reaches the whole library: every rung
    # but custom, whose reach is the folders their grants name.
    def current_library_whole? = !!current_membership&.library_role&.whole?

    # Whether the library being viewed is one the signed-in person belongs to.
    def current_library_reachable?
      current_user.present? && current_library.present? && current_library_member?
    end

    # Sends the caller to `url` in whatever way the caller can receive: a
    # stream to anything that asked for one (every Turbo form and every
    # fetch), JSON to a fetch that reads `{url}`, and an ordinary redirect to
    # a plain browser navigation, which has no Turbo to read a stream with.
    # Which of them a caller would rather have is its Accept header's order,
    # so Rails answers it.
    #
    # On the stream, a `navigate_frame` param navigates that frame (the
    # resource modal, say); without one it targets "_top", a whole visit
    # that leaves any frame the form was submitted from.
    def navigate_or_redirect(url, notice: nil, alert: nil)
      flash[:notice] = notice if notice
      flash[:alert] = alert if alert

      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream_navigate_frame(@navigate_frame || "_top", url) }
        format.json { render json: {url: url} }
        format.any { redirect_to url }
      end
    end

    # The navigate_frame stream action (factorin_library/turbo_streams.js).
    def turbo_stream_navigate_frame(frame_id, url)
      helpers.tag.turbo_stream(action: "navigate_frame", target: frame_id) do
        helpers.tag.template(url)
      end
    end

    # The 404 a stranger gets, whatever was refused, so a private record's
    # existence never leaks.
    def render_not_found
      respond_to do |format|
        # Inside the page's frame, a page that fills the frame: the static page
        # has no frame, which Turbo would show as missing content.
        format.html do
          if @turbo_frame
            render template: "factorin_library/not_found", status: :not_found
          else
            render file: Rails.public_path.join("404.html"), status: :not_found, layout: false
          end
        end
        format.json { render json: {error: t("factorin_library.flash.controller.not_found")}, status: :not_found }
      end
    end
  end
end
