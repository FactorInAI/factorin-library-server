# frozen_string_literal: true

# The folder rows a member's or an invitation's form posts
# (members/_grant_fields), for MembersController and InvitationsController.
module PostedGrants
  private

  # The rows posted under `scope`, in the shape LibraryGrantEditor.rows
  # reads, or nil when the form drew no folders, which leaves them as they
  # are. No rows posted is no folders: the form is the whole list. Read
  # rather than permitted, since .rows takes a folder id and a role from each
  # row and nothing else.
  def posted_grants(scope)
    return unless params.dig(scope, :grants_drawn).present?

    posted = params.dig(scope, :grants)
    posted.respond_to?(:to_unsafe_h) ? posted.to_unsafe_h : []
  end
end
