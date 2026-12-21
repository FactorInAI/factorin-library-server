# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_20_120000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "access_tokens", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "name"
    t.string "token_digest", null: false
    t.jsonb "scopes", default: [], null: false
    t.datetime "expires_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_access_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_access_tokens_on_user_id"
  end

  create_table "attachment_indexes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "content_item_id", null: false
    t.uuid "library_id", null: false
    t.uuid "folder_id"
    t.string "source", default: "local", null: false
    t.string "name", null: false
    t.string "path", null: false
    t.string "content_type", default: "application/octet-stream", null: false
    t.bigint "byte_size", default: 0, null: false
    t.string "ai_status"
    t.boolean "is_archived", default: false, null: false
    t.index ["content_item_id"], name: "index_attachment_indexes_on_content_item_id", unique: true
    t.index ["library_id", "ai_status"], name: "index_attachment_indexes_on_library_id_and_ai_status", where: "(ai_status IS NOT NULL)"
    t.index ["library_id", "folder_id"], name: "index_attachment_indexes_on_library_id_and_folder_id"
    t.index ["library_id", "path"], name: "index_attachment_indexes_on_library_id_and_path"
  end

  create_table "content_items", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "folder_id"
    t.string "kind", null: false
    t.string "name", null: false
    t.boolean "is_archived", default: false, null: false
    t.datetime "archived_at"
    t.datetime "written_at"
    t.index "folder_id, lower((name)::text)", name: "idx_ci_folder_name_active_uq", unique: true, where: "((is_archived = false) AND (folder_id IS NOT NULL))"
    t.index "library_id, lower((name)::text)", name: "idx_ci_root_name_active_uq", unique: true, where: "((is_archived = false) AND (folder_id IS NULL))"
    t.index ["folder_id"], name: "index_content_items_on_folder_id"
    t.index ["is_archived"], name: "index_content_items_on_is_archived"
    t.index ["kind"], name: "index_content_items_on_kind"
    t.index ["library_id"], name: "index_content_items_on_library_id"
    t.check_constraint "kind::text = ANY (ARRAY['note'::character varying, 'prompt'::character varying, 'attachment'::character varying]::text[])", name: "chk_content_items_kind"
  end

  create_table "content_links", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "source_id", null: false
    t.uuid "target_item_id"
    t.uuid "target_folder_id"
    t.text "reference", null: false
    t.index ["library_id"], name: "idx_content_links_unresolved", where: "((target_item_id IS NULL) AND (target_folder_id IS NULL))"
    t.index "source_id, md5(reference)", name: "idx_content_links_source_reference_uq", unique: true
    t.index ["target_folder_id"], name: "idx_content_links_target_folder"
    t.index ["target_item_id"], name: "idx_content_links_target_item"
    t.check_constraint "target_item_id IS NULL OR target_folder_id IS NULL", name: "chk_content_links_one_target"
  end

  create_table "content_requirements", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.string "content_type", null: false
    t.uuid "content_id", null: false
    t.string "requirement_type", null: false
    t.uuid "requirement_id"
    t.text "reference", null: false
    t.index ["content_type", "content_id", "reference"], name: "idx_content_req_reference_uq", unique: true
    t.index ["library_id"], name: "idx_content_req_unresolved", where: "(requirement_id IS NULL)"
    t.index ["requirement_type", "requirement_id"], name: "idx_content_req_requirement"
    t.check_constraint "content_type::text = ANY (ARRAY['ContentItem'::character varying, 'Folder'::character varying]::text[])", name: "content_requirements_content_type"
  end

  create_table "content_search_documents", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "content_item_id", null: false
    t.string "name", null: false
    t.text "body", default: "", null: false
    t.jsonb "frontmatter", default: {}, null: false
    t.virtual "search_vector", type: :tsvector, as: "((setweight(to_tsvector('english'::regconfig, translate((name)::text, '._-/'::text, '    '::text)), 'A'::\"char\") || setweight(to_tsvector('english'::regconfig, body), 'B'::\"char\")) || setweight(jsonb_to_tsvector('english'::regconfig, frontmatter, '[\"string\", \"numeric\"]'::jsonb), 'C'::\"char\"))", stored: true
    t.index ["content_item_id"], name: "idx_content_search_documents_item_uq", unique: true
    t.index ["library_id"], name: "idx_content_search_documents_library"
    t.index ["search_vector"], name: "idx_content_search_documents_vector", using: :gin
  end

  create_table "content_versions", force: :cascade do |t|
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.uuid "content_item_id", null: false
    t.uuid "user_id"
    t.uuid "origin_content_item_id"
    t.bigint "origin_content_version_id"
    t.integer "origin_version_number"
    t.bigint "rollback_content_version_id"
    t.integer "rollback_version_number"
    t.uuid "accepted_by_user_id"
    t.integer "version_number", null: false
    t.json "payload", null: false
    t.string "checksum", null: false
    t.string "schema_version", null: false
    t.string "source"
    t.text "message"
    t.text "diff"
    t.datetime "accepted_at"
    t.datetime "written_at"
    t.index ["content_item_id", "checksum", "version_number"], name: "idx_cv_item_checksum_version_uq", unique: true
    t.index ["content_item_id", "version_number"], name: "index_content_versions_on_content_item_id_and_version_number", unique: true
    t.index ["created_at"], name: "index_content_versions_on_created_at"
    t.index ["origin_content_item_id"], name: "index_content_versions_on_origin_content_item_id"
    t.index ["origin_content_version_id"], name: "index_content_versions_on_origin_content_version_id"
    t.index ["rollback_content_version_id"], name: "index_content_versions_on_rollback_content_version_id"
    t.index ["user_id"], name: "index_content_versions_on_user_id"
  end

  create_table "folders", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "parent_id"
    t.string "kind"
    t.string "name", null: false
    t.string "path", null: false
    t.string "license"
    t.boolean "is_archived", default: false, null: false
    t.datetime "archived_at"
    t.index "library_id, lower((name)::text)", name: "idx_folders_root_name_active_uq", unique: true, where: "((is_archived = false) AND (parent_id IS NULL))"
    t.index "library_id, lower((path)::text)", name: "idx_folders_library_path_active_uq", unique: true, where: "(is_archived = false)"
    t.index "parent_id, lower((name)::text)", name: "idx_folders_parent_name_active_uq", unique: true, where: "((is_archived = false) AND (parent_id IS NOT NULL))"
    t.index ["parent_id"], name: "index_folders_on_parent_id"
    t.check_constraint "kind IS NULL OR kind::text = 'skill'::text", name: "chk_folders_kind"
  end

  create_table "git_sources", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "sourceable_type", null: false
    t.uuid "sourceable_id", null: false
    t.string "source", default: "local", null: false
    t.string "source_url"
    t.string "source_path"
    t.string "default_branch", default: "main", null: false
    t.string "head_commit_sha", limit: 64
    t.datetime "synced_at"
    t.boolean "is_syncing", default: false, null: false
    t.boolean "auto_sync", default: false, null: false
    t.index ["sourceable_type", "sourceable_id"], name: "index_git_sources_on_sourceable_type_and_sourceable_id", unique: true
  end

  create_table "libraries", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "name", null: false
    t.string "slug", limit: 39, null: false
    t.index "lower((slug)::text)", name: "idx_libraries_slug_uq", unique: true
  end

  create_table "library_events", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.uuid "library_id", null: false
    t.uuid "content_item_id"
    t.uuid "folder_id"
    t.uuid "user_id"
    t.string "action", null: false
    t.string "source", null: false
    t.text "from_path"
    t.text "to_path"
    t.index ["content_item_id"], name: "index_library_events_on_content_item_id"
    t.index ["folder_id"], name: "index_library_events_on_folder_id"
    t.index ["library_id", "created_at"], name: "index_library_events_on_library_id_and_created_at"
    t.index ["user_id"], name: "index_library_events_on_user_id"
    t.check_constraint "(content_item_id IS NULL) <> (folder_id IS NULL)", name: "chk_library_events_one_subject"
    t.check_constraint "(action::text = ANY (ARRAY['moved'::character varying, 'renamed'::character varying]::text[])) = (from_path IS NOT NULL AND to_path IS NOT NULL)", name: "chk_library_events_paths"
    t.check_constraint "action::text = ANY (ARRAY['archived'::character varying, 'restored'::character varying, 'synced'::character varying, 'moved'::character varying, 'renamed'::character varying]::text[])", name: "chk_library_events_action"
  end

  create_table "library_grants", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "folder_id", null: false
    t.uuid "library_membership_id", null: false
    t.string "role", null: false
    t.index ["folder_id"], name: "index_library_grants_on_folder_id"
    t.index ["library_id"], name: "index_library_grants_on_library_id"
    t.index ["library_membership_id", "folder_id"], name: "index_library_grants_on_library_membership_id_and_folder_id", unique: true
    t.check_constraint "role::text = ANY (ARRAY['viewer'::character varying, 'editor'::character varying, 'member'::character varying]::text[])", name: "chk_library_grants_role"
  end

  create_table "library_invitations", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "invited_by_id"
    t.string "token", null: false
    t.string "name", null: false
    t.string "email", null: false
    t.string "role", default: "member", null: false
    t.jsonb "folder_grants", default: [], null: false
    t.index ["invited_by_id"], name: "index_library_invitations_on_invited_by_id"
    t.index ["library_id", "email"], name: "index_library_invitations_on_library_id_and_email", unique: true
    t.index ["token"], name: "index_library_invitations_on_token", unique: true
    t.check_constraint "role::text = ANY (ARRAY['custom'::character varying, 'viewer'::character varying, 'editor'::character varying, 'member'::character varying, 'admin'::character varying]::text[])", name: "chk_library_invitations_role"
  end

  create_table "library_memberships", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.uuid "user_id", null: false
    t.string "role", default: "member", null: false
    t.string "source"
    t.datetime "activation_dismissed_at"
    t.index ["library_id", "user_id"], name: "index_library_memberships_on_library_id_and_user_id", unique: true
    t.index ["user_id"], name: "index_library_memberships_on_user_id"
    t.check_constraint "role::text = ANY (ARRAY['custom'::character varying, 'viewer'::character varying, 'editor'::character varying, 'member'::character varying, 'admin'::character varying]::text[])", name: "chk_library_memberships_role"
  end

  create_table "library_slug_redirects", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "library_id", null: false
    t.string "slug", null: false
    t.index "lower((slug)::text)", name: "index_library_slug_redirects_on_lower_slug", unique: true
    t.index ["library_id"], name: "index_library_slug_redirects_on_library_id"
  end

  create_table "note_indexes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "content_item_id", null: false
    t.uuid "library_id", null: false
    t.uuid "folder_id"
    t.string "source", default: "local", null: false
    t.string "name", null: false
    t.string "path", null: false
    t.string "ai_status"
    t.boolean "is_archived", default: false, null: false
    t.index ["content_item_id"], name: "index_note_indexes_on_content_item_id", unique: true
    t.index ["library_id", "ai_status"], name: "index_note_indexes_on_library_id_and_ai_status", where: "(ai_status IS NOT NULL)"
    t.index ["library_id", "folder_id"], name: "index_note_indexes_on_library_id_and_folder_id"
    t.index ["library_id", "path"], name: "index_note_indexes_on_library_id_and_path"
  end

  create_table "prompt_indexes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "content_item_id", null: false
    t.uuid "library_id", null: false
    t.uuid "folder_id"
    t.string "source", default: "local", null: false
    t.string "name", null: false
    t.string "path", null: false
    t.integer "input_count", default: 0, null: false
    t.integer "output_count", default: 0, null: false
    t.string "ai_status"
    t.boolean "is_archived", default: false, null: false
    t.index ["content_item_id"], name: "index_prompt_indexes_on_content_item_id", unique: true
    t.index ["library_id", "ai_status"], name: "index_prompt_indexes_on_library_id_and_ai_status", where: "(ai_status IS NOT NULL)"
    t.index ["library_id", "folder_id"], name: "index_prompt_indexes_on_library_id_and_folder_id"
    t.index ["library_id", "path"], name: "index_prompt_indexes_on_library_id_and_path"
  end

  create_table "sessions", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "ip_address"
    t.string "user_agent"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "skill_indexes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.uuid "folder_id", null: false
    t.uuid "library_id", null: false
    t.string "source", default: "local", null: false
    t.string "name", null: false
    t.string "path", null: false
    t.string "label"
    t.string "description", null: false
    t.bigint "skill_md_byte_size", default: 0, null: false
    t.string "ai_status"
    t.boolean "is_archived", default: false, null: false
    t.index ["folder_id"], name: "index_skill_indexes_on_folder_id", unique: true
    t.index ["library_id", "ai_status"], name: "index_skill_indexes_on_library_id_and_ai_status", where: "(ai_status IS NOT NULL)"
    t.index ["library_id", "path"], name: "index_skill_indexes_on_library_id_and_path"
  end

  create_table "skill_versions", force: :cascade do |t|
    t.datetime "created_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.uuid "folder_id", null: false
    t.uuid "user_id"
    t.integer "version_number", null: false
    t.jsonb "manifest", default: {}, null: false
    t.string "checksum", null: false
    t.string "git_head_commit_sha", limit: 64
    t.string "source"
    t.index ["checksum"], name: "index_skill_versions_on_checksum"
    t.index ["folder_id", "version_number"], name: "index_skill_versions_on_folder_id_and_version_number", unique: true
    t.index ["folder_id"], name: "index_skill_versions_on_folder_id"
    t.index ["user_id"], name: "index_skill_versions_on_user_id"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "users", id: :uuid, default: -> { "gen_random_uuid()" }, force: :cascade do |t|
    t.string "email", null: false
    t.string "name"
    t.string "password_digest"
    t.boolean "admin", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index "lower((email)::text)", name: "index_users_on_lower_email", unique: true
  end

  add_foreign_key "access_tokens", "users", on_delete: :cascade
  add_foreign_key "attachment_indexes", "content_items", on_delete: :cascade
  add_foreign_key "content_items", "folders", on_delete: :cascade
  add_foreign_key "content_items", "libraries", on_delete: :cascade
  add_foreign_key "content_links", "content_items", column: "source_id", name: "fk_content_links_source", on_delete: :cascade
  add_foreign_key "content_links", "content_items", column: "target_item_id", name: "fk_content_links_target_item", on_delete: :nullify
  add_foreign_key "content_links", "folders", column: "target_folder_id", name: "fk_content_links_target_folder", on_delete: :nullify
  add_foreign_key "content_links", "libraries", name: "fk_content_links_library", on_delete: :cascade
  add_foreign_key "content_requirements", "libraries", on_delete: :cascade
  add_foreign_key "content_search_documents", "content_items", name: "fk_content_search_documents_item", on_delete: :cascade
  add_foreign_key "content_search_documents", "libraries", name: "fk_content_search_documents_library", on_delete: :cascade
  add_foreign_key "content_versions", "content_items", column: "origin_content_item_id", on_delete: :nullify
  add_foreign_key "content_versions", "content_items", on_delete: :cascade
  add_foreign_key "content_versions", "content_versions", column: "origin_content_version_id", on_delete: :nullify
  add_foreign_key "content_versions", "content_versions", column: "rollback_content_version_id", on_delete: :nullify
  add_foreign_key "content_versions", "users", column: "accepted_by_user_id", on_delete: :nullify
  add_foreign_key "content_versions", "users", on_delete: :nullify
  add_foreign_key "folders", "folders", column: "parent_id", on_delete: :cascade
  add_foreign_key "folders", "libraries", on_delete: :cascade
  add_foreign_key "library_events", "content_items", name: "fk_library_events_content_item", on_delete: :cascade
  add_foreign_key "library_events", "folders", name: "fk_library_events_folder", on_delete: :cascade
  add_foreign_key "library_events", "libraries", name: "fk_library_events_library", on_delete: :cascade
  add_foreign_key "library_events", "users", name: "fk_library_events_user", on_delete: :nullify
  add_foreign_key "library_grants", "folders", name: "fk_library_grants_folder", on_delete: :cascade
  add_foreign_key "library_grants", "libraries", name: "fk_library_grants_library", on_delete: :cascade
  add_foreign_key "library_grants", "library_memberships", name: "fk_library_grants_library_membership", on_delete: :cascade
  add_foreign_key "library_invitations", "libraries", on_delete: :cascade
  add_foreign_key "library_invitations", "users", column: "invited_by_id", on_delete: :nullify
  add_foreign_key "library_memberships", "libraries", on_delete: :cascade
  add_foreign_key "library_memberships", "users", on_delete: :cascade
  add_foreign_key "library_slug_redirects", "libraries", on_delete: :cascade
  add_foreign_key "note_indexes", "content_items", on_delete: :cascade
  add_foreign_key "prompt_indexes", "content_items", on_delete: :cascade
  add_foreign_key "sessions", "users", on_delete: :cascade
  add_foreign_key "skill_indexes", "folders", on_delete: :cascade
  add_foreign_key "skill_versions", "folders", on_delete: :cascade
  add_foreign_key "skill_versions", "users", on_delete: :nullify
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
end
