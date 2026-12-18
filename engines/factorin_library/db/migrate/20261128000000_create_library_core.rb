# frozen_string_literal: true

require "factorin_library/core_schema"

# The library core's tables, the baseline every host builds them from. A
# change to a core table after this is one more migration beside it, in this
# directory, which every host runs.
#
#   libraries, library_memberships, library_invitations,
#   library_slug_redirects, library_grants, folders, content_items,
#   content_versions, content_requirements, content_links,
#   content_search_documents, the four indexes, git_sources and
#   skill_versions
#
# One migration, in the column order the core keeps (timestamps, then the
# keys, then the attributes, then the flags and when they were set).
#
# Each host appends this directory to its config.paths["db/migrate"]. The
# host supplies the users table every user_id here points at (its uuid id is
# the whole of what the core asks of it), so its migration creating users
# runs ahead of this one. A host may add its own columns, indexes and
# constraints to these tables in its own migrations, and declares them to
# FactorinLibrary::CoreSchema as its additions.
#
# A database that built these tables before this migration existed does not
# run it: the host adopts it, in a migration of its own ahead of this one
# that holds the tables to this one (FactorinLibrary::CoreSchema.adopt!) and
# only then records this version. ids come from gen_random_uuid(), built into
# PostgreSQL since 13, so no extension is enabled.
#
# Irreversible: rolling it back would drop every library.
class CreateLibraryCore < ActiveRecord::Migration[8.1]
  # content_search_documents.search_vector: the name above the body, the body
  # above the frontmatter, in `english`, so a search for "link" finds "links";
  # a name's dots, dashes and slashes read as spaces, so "plan.md" is the
  # words "plan" and "md". Joined rather than squished: squish would collapse
  # the four spaces translate() maps "._-/" to.
  SEARCH_VECTOR = [
    "setweight(to_tsvector('english'::regconfig, translate(name::text, '._-/', '    ')), 'A')",
    "setweight(to_tsvector('english'::regconfig, body), 'B')",
    "setweight(jsonb_to_tsvector('english'::regconfig, frontmatter, '[\"string\", \"numeric\"]'::jsonb), 'C')"
  ].join(" || ")

  def up
    # Already built and adopted earlier in this same run of the migrations:
    # FactorinLibrary::CoreSchema.adopted! checks and gives way.
    return FactorinLibrary::CoreSchema.adopted!(self) if table_exists?(:libraries)

    create_table :libraries, id: :uuid do |t|
      t.timestamps
      t.string :name, null: false
      t.string :slug, limit: 39, null: false
    end
    add_index :libraries, "lower((slug)::text)", unique: true, name: "idx_libraries_slug_uq"

    create_table :library_memberships, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :user_id, null: false
      t.string :role, null: false, default: "member"
      t.string :source
      t.datetime :activation_dismissed_at
    end
    add_index :library_memberships, [:library_id, :user_id], unique: true
    add_index :library_memberships, :user_id
    add_foreign_key :library_memberships, :libraries, on_delete: :cascade
    add_foreign_key :library_memberships, :users, on_delete: :cascade
    add_check_constraint :library_memberships, "role IN ('custom', 'viewer', 'editor', 'member', 'admin')", name: "chk_library_memberships_role"

    # An invitation (LibraryInvitation): who is asked, by whom, the role they
    # join with and the folders they will hold a role on, and the token that
    # is its address. Accepting one makes the membership and deletes the row.
    # One library asks one address once; whoever invited may leave, and the
    # invitation stays with nobody named.
    create_table :library_invitations, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :invited_by_id
      t.string :token, null: false
      t.string :name, null: false
      t.string :email, null: false
      t.string :role, null: false, default: "member"
      t.jsonb :folder_grants, null: false, default: []
    end
    add_index :library_invitations, :token, unique: true
    add_index :library_invitations, [:library_id, :email], unique: true
    add_index :library_invitations, :invited_by_id
    add_foreign_key :library_invitations, :libraries, on_delete: :cascade
    add_foreign_key :library_invitations, :users, column: :invited_by_id, on_delete: :nullify
    add_check_constraint :library_invitations, "role IN ('custom', 'viewer', 'editor', 'member', 'admin')", name: "chk_library_invitations_role"

    # A library's former slugs (LibrarySlugRedirect), each still its
    # library's, unique without regard to case as current slugs are.
    create_table :library_slug_redirects, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.string :slug, null: false
    end
    add_index :library_slug_redirects, "lower((slug)::text)", unique: true, name: "index_library_slug_redirects_on_lower_slug"
    add_index :library_slug_redirects, :library_id
    add_foreign_key :library_slug_redirects, :libraries, on_delete: :cascade

    create_table :folders, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :parent_id
      t.string :kind
      t.string :name, null: false
      t.string :path, null: false
      t.string :license
      t.boolean :is_archived, null: false, default: false
      # When it was archived (FolderRestorer tells what was archived since a
      # point in time by it); null while it is not.
      t.datetime :archived_at
    end
    add_index :folders, "library_id, lower((path)::text)", unique: true, where: "is_archived = false", name: "idx_folders_library_path_active_uq"
    add_index :folders, "parent_id, lower((name)::text)", unique: true, where: "is_archived = false AND parent_id IS NOT NULL", name: "idx_folders_parent_name_active_uq"
    add_index :folders, "library_id, lower((name)::text)", unique: true, where: "is_archived = false AND parent_id IS NULL", name: "idx_folders_root_name_active_uq"
    add_index :folders, :parent_id
    add_foreign_key :folders, :libraries, on_delete: :cascade
    add_foreign_key :folders, :folders, column: :parent_id, on_delete: :cascade
    add_check_constraint :folders, "kind IS NULL OR kind = 'skill'", name: "chk_folders_kind"

    create_table :content_items, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :folder_id
      t.string :kind, null: false
      t.string :name, null: false
      t.boolean :is_archived, null: false, default: false
      t.datetime :archived_at
    end
    add_index :content_items, "folder_id, lower((name)::text)", unique: true, where: "is_archived = false AND folder_id IS NOT NULL", name: "idx_ci_folder_name_active_uq"
    add_index :content_items, "library_id, lower((name)::text)", unique: true, where: "is_archived = false AND folder_id IS NULL", name: "idx_ci_root_name_active_uq"
    add_index :content_items, :folder_id
    add_index :content_items, :is_archived
    add_index :content_items, :kind
    add_index :content_items, :library_id
    add_foreign_key :content_items, :libraries, on_delete: :cascade
    add_foreign_key :content_items, :folders, on_delete: :cascade
    add_check_constraint :content_items, "kind IN ('note', 'prompt', 'attachment')", name: "chk_content_items_kind"

    create_table :content_versions do |t|
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
      t.uuid :content_item_id, null: false
      t.uuid :user_id
      t.uuid :origin_content_item_id
      t.bigint :origin_content_version_id
      t.integer :origin_version_number
      t.bigint :rollback_content_version_id
      t.integer :rollback_version_number
      t.uuid :accepted_by_user_id
      t.integer :version_number, null: false
      t.json :payload, null: false
      t.string :checksum, null: false
      t.string :schema_version, null: false
      t.string :source
      t.text :message
      t.text :diff
      t.datetime :accepted_at
    end
    add_index :content_versions, [:content_item_id, :checksum, :version_number], unique: true, name: "idx_cv_item_checksum_version_uq"
    add_index :content_versions, [:content_item_id, :version_number], unique: true
    add_index :content_versions, :created_at
    add_index :content_versions, :origin_content_item_id
    add_index :content_versions, :origin_content_version_id
    add_index :content_versions, :rollback_content_version_id
    add_index :content_versions, :user_id
    add_foreign_key :content_versions, :content_items, on_delete: :cascade
    add_foreign_key :content_versions, :users, on_delete: :nullify
    add_foreign_key :content_versions, :users, column: :accepted_by_user_id, on_delete: :nullify
    add_foreign_key :content_versions, :content_items, column: :origin_content_item_id, on_delete: :nullify
    add_foreign_key :content_versions, :content_versions, column: :origin_content_version_id, on_delete: :nullify
    add_foreign_key :content_versions, :content_versions, column: :rollback_content_version_id, on_delete: :nullify

    # What a requirement names is the core's (a skill, a Folder) or the
    # host's (FactorinLibrary.config.integration_type), so ContentRequirement
    # checks requirement_type and the table does not.
    create_table :content_requirements, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.string :content_type, null: false
      t.uuid :content_id, null: false
      t.string :requirement_type, null: false
      t.uuid :requirement_id
      t.text :reference, null: false
    end
    add_index :content_requirements, [:content_type, :content_id, :reference], unique: true, name: "idx_content_req_reference_uq"
    add_index :content_requirements, [:requirement_type, :requirement_id], name: "idx_content_req_requirement"
    add_index :content_requirements, :library_id, where: "requirement_id IS NULL", name: "idx_content_req_unresolved"
    add_foreign_key :content_requirements, :libraries, on_delete: :cascade
    add_check_constraint :content_requirements, "content_type IN ('ContentItem', 'Folder')", name: "content_requirements_content_type"

    # Two projections of a file's current version, rebuilt from the files at
    # any time (`bin/rails links:rebuild`) and never written by hand.
    #
    # content_links: the links a note or prompt writes in its body, each
    # naming the file (target_item_id) or skill (target_folder_id) it
    # resolves to, or neither when it is broken. A reference is kept whole,
    # and its uniqueness per file asked of its digest, so a reference too
    # long for an index entry is still a link.
    create_table :content_links, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :source_id, null: false
      t.uuid :target_item_id
      t.uuid :target_folder_id
      t.text :reference, null: false
    end
    add_index :content_links, "source_id, md5(reference)", unique: true, name: "idx_content_links_source_reference_uq"
    add_index :content_links, :target_item_id, name: "idx_content_links_target_item"
    add_index :content_links, :target_folder_id, name: "idx_content_links_target_folder"
    add_index :content_links, :library_id, where: "target_item_id IS NULL AND target_folder_id IS NULL",
      name: "idx_content_links_unresolved"
    add_foreign_key :content_links, :libraries, on_delete: :cascade, name: "fk_content_links_library"
    add_foreign_key :content_links, :content_items, column: :source_id, on_delete: :cascade, name: "fk_content_links_source"
    add_foreign_key :content_links, :content_items, column: :target_item_id, on_delete: :nullify, name: "fk_content_links_target_item"
    add_foreign_key :content_links, :folders, column: :target_folder_id, on_delete: :nullify, name: "fk_content_links_target_folder"
    add_check_constraint :content_links, "target_item_id IS NULL OR target_folder_id IS NULL", name: "chk_content_links_one_target"

    # content_search_documents: what a ranked search reads, one row per file:
    # its name, body and frontmatter, and the tsvector generated from them.
    create_table :content_search_documents, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :content_item_id, null: false
      t.string :name, null: false
      t.text :body, null: false, default: ""
      t.jsonb :frontmatter, null: false, default: {}
      t.virtual :search_vector, type: :tsvector, as: SEARCH_VECTOR, stored: true
    end
    add_index :content_search_documents, :content_item_id, unique: true, name: "idx_content_search_documents_item_uq"
    add_index :content_search_documents, :library_id, name: "idx_content_search_documents_library"
    add_index :content_search_documents, :search_vector, using: :gin, name: "idx_content_search_documents_vector"
    add_foreign_key :content_search_documents, :libraries, on_delete: :cascade, name: "fk_content_search_documents_library"
    add_foreign_key :content_search_documents, :content_items, on_delete: :cascade, name: "fk_content_search_documents_item"

    create_table :note_indexes do |t|
      t.timestamps
      t.uuid :content_item_id, null: false
      t.uuid :library_id, null: false
      t.uuid :folder_id
      t.string :source, null: false, default: "local"
      t.string :name, null: false
      t.string :path, null: false
      t.string :ai_status
      t.boolean :is_archived, null: false, default: false
    end
    add_index :note_indexes, :content_item_id, unique: true
    add_index :note_indexes, [:library_id, :ai_status], where: "ai_status IS NOT NULL"
    add_index :note_indexes, [:library_id, :folder_id]
    add_index :note_indexes, [:library_id, :path]
    add_foreign_key :note_indexes, :content_items, on_delete: :cascade

    create_table :prompt_indexes do |t|
      t.timestamps
      t.uuid :content_item_id, null: false
      t.uuid :library_id, null: false
      t.uuid :folder_id
      t.string :source, null: false, default: "local"
      t.string :name, null: false
      t.string :path, null: false
      t.integer :input_count, null: false, default: 0
      t.integer :output_count, null: false, default: 0
      t.string :ai_status
      t.boolean :is_archived, null: false, default: false
    end
    add_index :prompt_indexes, :content_item_id, unique: true
    add_index :prompt_indexes, [:library_id, :ai_status], where: "ai_status IS NOT NULL"
    add_index :prompt_indexes, [:library_id, :folder_id]
    add_index :prompt_indexes, [:library_id, :path]
    add_foreign_key :prompt_indexes, :content_items, on_delete: :cascade

    create_table :attachment_indexes do |t|
      t.timestamps
      t.uuid :content_item_id, null: false
      t.uuid :library_id, null: false
      t.uuid :folder_id
      t.string :source, null: false, default: "local"
      t.string :name, null: false
      t.string :path, null: false
      t.string :content_type, null: false, default: "application/octet-stream"
      t.bigint :byte_size, null: false, default: 0
      t.string :ai_status
      t.boolean :is_archived, null: false, default: false
    end
    add_index :attachment_indexes, :content_item_id, unique: true
    add_index :attachment_indexes, [:library_id, :ai_status], where: "ai_status IS NOT NULL"
    add_index :attachment_indexes, [:library_id, :folder_id]
    add_index :attachment_indexes, [:library_id, :path]
    add_foreign_key :attachment_indexes, :content_items, on_delete: :cascade

    create_table :skill_indexes do |t|
      t.timestamps
      t.uuid :folder_id, null: false
      t.uuid :library_id, null: false
      t.string :source, null: false, default: "local"
      t.string :name, null: false
      t.string :path, null: false
      t.string :label
      t.string :description, null: false
      t.bigint :skill_md_byte_size, null: false, default: 0
      t.string :ai_status
      t.boolean :is_archived, null: false, default: false
    end
    add_index :skill_indexes, :folder_id, unique: true
    add_index :skill_indexes, [:library_id, :ai_status], where: "ai_status IS NOT NULL"
    add_index :skill_indexes, [:library_id, :path]
    add_foreign_key :skill_indexes, :folders, on_delete: :cascade

    create_table :library_grants, id: :uuid do |t|
      t.timestamps
      t.uuid :library_id, null: false
      t.uuid :folder_id, null: false
      t.uuid :library_membership_id, null: false
      t.string :role, null: false
    end
    add_index :library_grants, :folder_id
    add_index :library_grants, :library_id
    add_index :library_grants, [:library_membership_id, :folder_id], unique: true
    add_foreign_key :library_grants, :folders, on_delete: :cascade, name: "fk_library_grants_folder"
    add_foreign_key :library_grants, :libraries, on_delete: :cascade, name: "fk_library_grants_library"
    add_foreign_key :library_grants, :library_memberships, on_delete: :cascade, name: "fk_library_grants_library_membership"
    add_check_constraint :library_grants, "role IN ('viewer', 'editor', 'member')", name: "chk_library_grants_role"

    # What a git source belongs to is the core's (a mirrored Folder) or the
    # host's, so the table names no sourceable_type.
    create_table :git_sources, id: :uuid do |t|
      t.timestamps
      t.string :sourceable_type, null: false
      t.uuid :sourceable_id, null: false
      t.string :source, null: false, default: "local"
      t.string :source_url
      t.string :source_path
      t.string :default_branch, null: false, default: "main"
      t.string :head_commit_sha, limit: 64
      t.datetime :synced_at
      t.boolean :is_syncing, null: false, default: false
      t.boolean :auto_sync, null: false, default: false
    end
    add_index :git_sources, [:sourceable_type, :sourceable_id], unique: true

    create_table :skill_versions do |t|
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
      t.uuid :folder_id, null: false
      t.uuid :user_id
      t.integer :version_number, null: false
      t.jsonb :manifest, null: false, default: {}
      t.string :checksum, null: false
      t.string :git_head_commit_sha, limit: 64
      t.string :source
    end
    add_index :skill_versions, :checksum
    add_index :skill_versions, :folder_id
    add_index :skill_versions, [:folder_id, :version_number], unique: true
    add_index :skill_versions, :user_id
    add_foreign_key :skill_versions, :users, on_delete: :nullify
    add_foreign_key :skill_versions, :folders, on_delete: :cascade
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "rolling back the library core's baseline would drop every library"
  end
end
