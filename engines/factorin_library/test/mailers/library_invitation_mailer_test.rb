# frozen_string_literal: true

require "test_helper"

# The email an invitation is sent in (LibraryInvitationMailer): to the
# invitee, naming who asked and which library, with the link that opens it.
class LibraryInvitationMailerTest < ActionMailer::TestCase
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Garden shed", owner: @admin)
    @invitation = LibraryInvitation.create!(library: @library, invited_by: @admin, name: "Ada", email: email_for("ada"))
  end

  test "it carries the link, names the library, and comes from the configured sender" do
    mail = LibraryInvitationMailer.with(invitation: @invitation).invitation

    assert_equal [@invitation.email], mail.to
    assert_equal [Mail::Address.new(FactorinLibrary.config.mail_from).address], mail.from
    assert_includes mail.subject, "Garden shed"
    assert_includes mail.html_part.body.to_s, "/invitations/#{@invitation.token}"
    assert_includes mail.text_part.body.to_s, "/invitations/#{@invitation.token}"
  end

  test "an invitation whose inviter has left still names the library" do
    @invitation.update_columns(invited_by_id: nil)

    mail = LibraryInvitationMailer.with(invitation: @invitation.reload).invitation

    assert_includes mail.subject, "Garden shed"
  end
end
