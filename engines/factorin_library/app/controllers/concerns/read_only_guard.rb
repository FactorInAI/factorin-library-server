# frozen_string_literal: true

# Refuses a write to a library that is closed to writes (Library#read_only?).
# A page drawn for such a library renders read-only, which is presentation: a
# stale tab, a bookmarked form or curl would still write. This is the half
# that refuses. A new form is refused before it is drawn too, since an unsaved
# item cannot be presented as existing read-only content.
#
# Every surface that writes asks the same question of the library; this is
# the pages' answer. How a page is refused is #refuse_read_only_write: by
# default a notice saying why (FactorinLibrary.config.closed_library_message),
# and for a new form the read-only page in its place
# (FactorinLibrary::ReadOnlyPageComponent),
# and a host answers it in its own words through the :read_only_guard load
# hook, as it answers which of its own controllers are never refused
# (#read_only_guard_exempt?).
module ReadOnlyGuard
  extend ActiveSupport::Concern

  SAFE_METHODS = %w[GET HEAD OPTIONS].freeze

  included do
    # nil gates everything; :all gates nothing; an array of action names gates
    # everything but those.
    class_attribute :read_only_guard_skips, default: nil, instance_writer: false
  end

  class_methods do
    # For a controller, or the actions of one, that is how somebody leaves
    # the closed state, or that takes access away rather than writing.
    def skip_read_only_guard!(only: nil)
      self.read_only_guard_skips = only ? Array(only).map(&:to_s) : :all
    end
  end

  private

  def refuse_write_when_read_only
    skips = self.class.read_only_guard_skips
    return if skips == :all
    return if skips.is_a?(Array) && skips.include?(action_name)
    return if SAFE_METHODS.include?(request.request_method) && action_name != "new"
    return if read_only_guard_exempt?
    return unless current_library&.read_only?

    refuse_read_only_write
  end

  # Whether this controller is never refused, whatever it is asked: a host's
  # sign-in and sign-out, say. None by default.
  def read_only_guard_exempt? = false

  # The refusal: the closed library's reason, in each format the way that
  # format shows a person something.
  def refuse_read_only_write
    message = FactorinLibrary.config.closed_library_message.call(current_library).to_s.upcase_first

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.prepend("toasts", Ui::ToastComponent.new(message: message, type: :alert)),
          status: :forbidden
      end
      format.html do
        # A new form has nowhere to go back to that would say why, so it is
        # replaced by the page that does (factorin_library/read_only).
        next render("factorin_library/read_only", status: :forbidden) if action_name == "new"

        flash[:alert] = message
        redirect_back_or_to main_app.root_path
      end
      format.json { render json: {error: message}, status: :forbidden }
      format.any { head :forbidden }
    end
  end

  ActiveSupport.run_load_hooks(:read_only_guard, self)
end
