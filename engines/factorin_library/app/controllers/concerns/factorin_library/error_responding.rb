# frozen_string_literal: true

module FactorinLibrary
  # How a library page answers a write that was refused or failed: in each
  # format the way that format shows a person something. A toast stream for
  # Turbo, which is what a form or a context menu asks for; a flash and a
  # redirect for HTML; an error body for JSON.
  module ErrorResponding
    extend ActiveSupport::Concern

    private

    # The rescue for a write whose service raised: a blocked save
    # (ActiveRecord::RecordInvalid), a write into a mirror, a refusal.
    def respond_with_service_error(error, redirect_url:)
      message = error.message

      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.prepend("toasts", Ui::ToastComponent.new(message: message, type: :alert)),
            status: :unprocessable_content
        end
        format.html do
          flash[:alert] = message
          redirect_back_or_to redirect_url
        end
        format.json { render json: {error: message}, status: :unprocessable_content }
      end
    end

    # A stream that shows why `record` was not saved, for the endpoints whose
    # script renders the stream it is answered with.
    def save_error_toast_stream(record)
      turbo_stream.prepend("toasts", Ui::ToastComponent.new(message: record.errors.full_messages.to_sentence, type: :alert))
    end
  end
end
