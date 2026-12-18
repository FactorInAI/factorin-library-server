# frozen_string_literal: true

# What the person looking may do with the record a page is about, asked once
# per request (ContentAccess) and read by the page through helpers:
#
#   viewer_editable    the page offers its writes
#   viewer_member      the member's library role reaches the whole library
#   viewer_histories   the Version history tab is drawn
#   viewer_archivable  Delete is offered
#   viewer_annotatable the record's metadata may be changed, mirror or not
#   viewer_adds        the library's lists offer to make a new thing
#   viewer_access      the ContentAccess itself, for a component that asks it
#
# An action that serves library content calls #set_content_access first, which
# answers the 404 a stranger gets for anyone who cannot read the record; a
# form calls #set_editing_access.
module ContentAccessControl
  extend ActiveSupport::Concern

  included do
    helper_method :viewer_editable, :viewer_member, :viewer_histories, :viewer_archivable, :viewer_annotatable, :viewer_adds,
      :viewer_access
  end

  private

  # The record's ContentAccess, or nil where the page is about no record.
  def viewer_access
    @content_access
  end

  # Gated on the library's write access, not just the viewer's rights: a
  # library closed to writes makes its own content read-only for everybody,
  # its members included. Applied in the reader rather than at each
  # assignment so no caller can set @viewer_editable = true past the gate.
  def viewer_editable
    @viewer_editable && !current_library&.read_only?
  end

  # Whether the viewer's library role reaches the whole library, whatever
  # they may write in it (ContentAccess#whole?). What such a member keeps
  # where nothing is editable (inside a GitHub mirror) asks this rather than
  # viewer_editable: the mirror's sync row, the options menu's read-only rows,
  # the library root in a folder picker. A custom member never has it,
  # whatever a grant lets them write: their reach is the granted folders.
  def viewer_member
    @content_access ? @content_access.whole? : current_library_whole?
  end

  # Whether the viewer's role reaches Delete, which archives and is
  # destructive (ContentAccess#role_permits?): an Editor edits and does not
  # remove. Only the role, because the options menu asks the thing's own
  # read-only state beside it, and a mirror's root is removable.
  def viewer_archivable
    @content_access.nil? || @content_access.role_permits?(:archive)
  end

  # Whether the viewer may change local metadata (ContentAccess#annotatable?).
  # Not viewer_editable, which a mirror closes: what the repository owns is
  # the bytes, and the metadata is the library's. So a member annotates a
  # mirrored skill wherever it sits, and a closed library closes it anyway.
  def viewer_annotatable
    annotatable = @content_access ? @content_access.annotatable? :
      !!LibraryRole.for(current_user, current_library)&.permits?(:annotate)
    !!annotatable && !current_library&.read_only?
  end

  # Whether the library's own page and each kind's list offer Add and New: a
  # member, outside a library closed to writes, whose library role creates.
  # What these open lands at the library root, which no grant writes, so a
  # custom member is not offered them and makes a thing from a granted
  # folder's New menu instead. The write is refused where it is made either
  # way; this is only what the two pages agree to offer.
  def viewer_adds
    return false unless current_library && current_library_member? && !current_library.read_only?

    !!LibraryRole.for(current_user, current_library)&.permits?(:create)
  end

  # Whether the Version history tab is drawn (ContentAccess#histories?):
  # history goes with reading, so whoever reads the record reads how it got
  # there. A page with no record to ask about is the whole library's.
  def viewer_histories
    @content_access ? @content_access.histories? : current_library_whole?
  end

  # The role's half for what has no content record to ask ContentAccess
  # about. The action is a key of ContentAccess.action_effects, and anyone
  # without a role is refused too.
  def require_role_permits(action)
    return true if LibraryRole.for(current_user, current_library)&.permits?(action)
    render_not_found
    false
  end

  # For the actions that are about history and nothing else: a viewer without
  # it gets the same 404 as a viewer who cannot see the record.
  def require_histories(resource)
    return true if ContentAccess.for(current_user, resource).histories?
    render_not_found
    false
  end

  # For the new and edit renders, which the route has already authorized: a
  # library role that writes, or a grant that writes at the destination
  # (GrantScoped#authorize_granted_write). A new form is editable by
  # construction; everything else the form draws (the history tabs, the
  # whole-library rows) is ContentAccess's answer about the record.
  #
  # Ask what the viewer may change, rather than assert it: a member inside a
  # mirror must not get at ?mode=edit the page their own show action refuses
  # to offer Edit for. Which fields a partially editable row still owns is
  # the page's business (Folders::PageComponent#license_only_editable?), not
  # a blanket yes here.
  def set_editing_access(resource = nil)
    @content_access = ContentAccess.for(current_user, resource) if resource
    @viewer_editable = resource ? @content_access.editable? : true
  end

  # Call at the top of any show action that serves library content.
  # Returns false (and renders 404) if the resource is not viewable;
  # otherwise sets @viewer_editable and returns true.
  # Usage: `return unless set_content_access(@resource)`
  def set_content_access(resource)
    @content_access = ContentAccess.for(current_user, resource)
    unless @content_access.viewable?
      render_not_found
      return false
    end
    # #editable?, so a member inside a GitHub mirror reads without being
    # offered a write. What that member keeps is asked separately: the
    # mirror's sync row is viewer_member.
    @viewer_editable = @content_access.editable?
    true
  end
end
