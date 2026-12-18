# frozen_string_literal: true

# The email that carries an invitation's link (LibraryInvitation#deliver):
# who invited, to which library, and the link that opens the invitation's
# page, where it is accepted. It names the library in its subject, since a
# message arrives with nothing around it to say which.
#
# It is sent from FactorinLibrary.config.mail_from, through whatever delivery
# the host configures for Action Mailer, and its link is built on the host's
# default_url_options.
class LibraryInvitationMailer < ActionMailer::Base
  include PersonNameHelper

  layout "factorin_library/mailer"

  default from: -> { FactorinLibrary.config.mail_from }

  def invitation
    @invitation = params[:invitation]
    @library = @invitation.library
    @inviter = @invitation.invited_by&.then { person_name(it) }
    @url = invitation_url(@invitation)

    subject = if @inviter
      t("factorin_library.invitation_mail.subject", inviter: @inviter, library: @library.name)
    else
      t("factorin_library.invitation_mail.subject_anonymous", library: @library.name)
    end
    mail(to: @invitation.email, subject: subject)
  end
end
