# frozen_string_literal: true

# One member's form: their role (members/_role_field) and the folders they
# hold a role on (members/_grant_fields, LibraryGrantEditor), saved together
# by MembersController#update. A role the host locks (#member_locked? on the
# controller) is shown and not changed.
#
# A host adds to it through a slot, from a module prepended through the
# :members_form_component load hook:
#
#   extra_fields  fields after the folders, posted under #param_key with the
#                 rest and read by the host's after_member_saved
#
# What a filling module reads: #membership (its `user` and `library`),
# #param_key and #locked?.
class Members::FormComponent < FactorinLibrary::Component
  renders_many :extra_fields

  def initialize(membership:, grant_editor:, locked: false)
    @membership = membership
    @grant_editor = grant_editor
    @locked = locked
  end

  attr_reader :membership, :grant_editor

  def library = membership.library

  def locked? = @locked

  # The key every field posts under, the host's included.
  def param_key = "membership"

  def url = helpers.library_member_path(library.slug, membership)

  def cancel_path = helpers.library_members_path(library.slug)

  ActiveSupport.run_load_hooks(:members_form_component, self)
end
