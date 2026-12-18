# Where this server mentions the hosted edition (CloudAds): after an upload
# that stored a Word document or a PDF as a file, from any form
# (CloudAdUploads); under the note form's drop zone (CloudAdNotesController);
# above the name of a prompt (CloudAdContentItemsPageComponent) and of a mirror
# or a skill (CloudAdFoldersPageComponent); on a new mirror's form with no
# GitHub token (CloudAdMirrorsSourceComponent); on People, for an
# admin (CloudAdMembersListComponent); on the invite form with no email
# (CloudAdInvitationsFormComponent); and on a library's settings
# (CloudAdLibrarySettingsController). Access tokens and Server are this
# server's own pages and draw theirs themselves. Run on every load of the
# engine's classes, so a reload is picked up.
ActiveSupport.on_load(:notes_controller) { include CloudAdUploads, CloudAdNotesController }
ActiveSupport.on_load(:prompts_controller) { include CloudAdUploads }
ActiveSupport.on_load(:attachments_controller) { include CloudAdUploads }
ActiveSupport.on_load(:folders_controller) { include CloudAdUploads }
ActiveSupport.on_load(:content_items_page_component) { prepend CloudAdContentItemsPageComponent }
ActiveSupport.on_load(:folders_page_component) { prepend CloudAdFoldersPageComponent }
ActiveSupport.on_load(:members_list_component) { prepend CloudAdMembersListComponent }
ActiveSupport.on_load(:mirrors_source_component) { prepend CloudAdMirrorsSourceComponent }
ActiveSupport.on_load(:invitations_form_component) { prepend CloudAdInvitationsFormComponent }
ActiveSupport.on_load(:library_settings_controller) { include CloudAdLibrarySettingsController }
