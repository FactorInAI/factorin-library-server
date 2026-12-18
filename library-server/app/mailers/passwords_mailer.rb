# The email that carries a password reset's link (PasswordsController). The
# link lasts as long as Rails's password reset token, 15 minutes, and stops
# working once the password changes.
class PasswordsMailer < ActionMailer::Base
  layout "factorin_library/mailer"

  default from: -> { FactorinLibrary.config.mail_from }

  def reset(user)
    @user = user
    mail subject: t(".subject"), to: user.email
  end
end
