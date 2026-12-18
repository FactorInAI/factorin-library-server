# frozen_string_literal: true

# An invitation's form, to make one or to change one: whom it asks (a name
# and an email), the role they will join with (members/_role_field) and the
# folders they will hold a role on (members/_grant_fields).
#
# A host adds to it through two slots, from a module prepended through the
# :invitations_form_component load hook:
#
#   intro   what is said first, above the fields (how the invitation will
#           reach them, say)
#   notice  what is said above the button, where it is pressed (what
#           inviting somebody costs, say)
#
# What a filling module reads: #invitation (its `library`) and #new_record?.
class Invitations::FormComponent < FactorinLibrary::Component
  renders_one :intro
  renders_one :notice

  def initialize(invitation:)
    @invitation = invitation
  end

  attr_reader :invitation

  def library = invitation.library

  def new_record? = !invitation.persisted?

  def param_key = "invitation"

  def url
    new_record? ? helpers.library_invitations_path(library.slug) : helpers.library_invitation_path(library.slug, invitation)
  end

  def submit_label = new_record? ? t("factorin_library.invitations.send") : t("factorin_library.invitations.save")

  def cancel_path = helpers.library_members_path(library.slug)

  ActiveSupport.run_load_hooks(:invitations_form_component, self)
end
