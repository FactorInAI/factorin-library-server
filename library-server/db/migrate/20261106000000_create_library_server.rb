# This host's own tables: its logins and their sessions and access tokens,
# and Solid Queue's job queue. The core's tables are not this host's: the
# engine's migrations build them (engines/factorin_library/db/migrate, on
# config.paths["db/migrate"]). Every user_id in the core's tables points at
# users, so this runs ahead of the engine's baseline.
#
# A login is Rails's own authentication: a session is a row (Session), found
# by a signed cookie, so signing out ends it on the server and a password
# reset ends every other. A login's password is for the sign-in page, and
# nullable: a login provisioned without one signs in only once an
# administrator sets one (`library_server:password`). The server's first
# login is its admin. An access token carries the name its person gave it,
# and ends on its own (expires_at) or when it is revoked (revoked_at).
#
# The jobs the library enqueues (a mirror's sync, a version's diff, an
# invitation's email) are rows here, so a restart or a deploy loses none, and
# the nightly mirror sync is a recurring task (config/recurring.yml). One
# database, so one backup holds the library and its queue. The queue's schema
# is Solid Queue's own, at the version the Gemfile pins.
class CreateLibraryServer < ActiveRecord::Migration[8.1]
  def change
    create_table :users, id: :uuid do |t|
      t.string :email, null: false
      t.string :name
      t.string :password_digest
      t.boolean :admin, null: false, default: false
      t.timestamps
    end
    add_index :users, "lower((email)::text)", unique: true, name: "index_users_on_lower_email"

    create_table :sessions, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: {on_delete: :cascade}
      t.string :ip_address
      t.string :user_agent
      t.timestamps
    end

    create_table :access_tokens, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: {on_delete: :cascade}
      t.string :name
      t.string :token_digest, null: false, index: {unique: true}
      t.jsonb :scopes, null: false, default: []
      t.datetime :expires_at
      t.datetime :revoked_at
      t.timestamps
    end

    create_table :solid_queue_jobs do |t|
      t.string :queue_name, null: false
      t.string :class_name, null: false, index: true
      t.text :arguments
      t.integer :priority, default: 0, null: false
      t.string :active_job_id, index: true
      t.datetime :scheduled_at
      t.datetime :finished_at, index: true
      t.string :concurrency_key
      t.timestamps
      t.index [:queue_name, :finished_at], name: "index_solid_queue_jobs_for_filtering"
      t.index [:scheduled_at, :finished_at], name: "index_solid_queue_jobs_for_alerting"
    end

    create_table :solid_queue_blocked_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.string :queue_name, null: false
      t.integer :priority, default: 0, null: false
      t.string :concurrency_key, null: false
      t.datetime :expires_at, null: false
      t.datetime :created_at, null: false
      t.index [:concurrency_key, :priority, :job_id], name: "index_solid_queue_blocked_executions_for_release"
      t.index [:expires_at, :concurrency_key], name: "index_solid_queue_blocked_executions_for_maintenance"
    end

    create_table :solid_queue_claimed_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.bigint :process_id
      t.datetime :created_at, null: false
      t.index [:process_id, :job_id]
    end

    create_table :solid_queue_failed_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.text :error
      t.datetime :created_at, null: false
    end

    create_table :solid_queue_pauses do |t|
      t.string :queue_name, null: false, index: {unique: true}
      t.datetime :created_at, null: false
    end

    create_table :solid_queue_processes do |t|
      t.string :kind, null: false
      t.datetime :last_heartbeat_at, null: false, index: true
      t.bigint :supervisor_id, index: true
      t.integer :pid, null: false
      t.string :hostname
      t.text :metadata
      t.datetime :created_at, null: false
      t.string :name, null: false
      t.index [:name, :supervisor_id], unique: true
    end

    create_table :solid_queue_ready_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.string :queue_name, null: false
      t.integer :priority, default: 0, null: false
      t.datetime :created_at, null: false
      t.index [:priority, :job_id], name: "index_solid_queue_poll_all"
      t.index [:queue_name, :priority, :job_id], name: "index_solid_queue_poll_by_queue"
    end

    create_table :solid_queue_recurring_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.string :task_key, null: false
      t.datetime :run_at, null: false
      t.datetime :created_at, null: false
      t.index [:task_key, :run_at], unique: true
    end

    create_table :solid_queue_recurring_tasks do |t|
      t.string :key, null: false, index: {unique: true}
      t.string :schedule, null: false
      t.string :command, limit: 2048
      t.string :class_name
      t.text :arguments
      t.string :queue_name
      t.integer :priority, default: 0
      t.boolean :static, default: true, null: false, index: true
      t.text :description
      t.timestamps
    end

    create_table :solid_queue_scheduled_executions do |t|
      t.references :job, null: false, index: {unique: true}, foreign_key: {to_table: :solid_queue_jobs, on_delete: :cascade}
      t.string :queue_name, null: false
      t.integer :priority, default: 0, null: false
      t.datetime :scheduled_at, null: false
      t.datetime :created_at, null: false
      t.index [:scheduled_at, :priority, :job_id], name: "index_solid_queue_dispatch_all"
    end

    create_table :solid_queue_semaphores do |t|
      t.string :key, null: false, index: {unique: true}
      t.integer :value, default: 1, null: false
      t.datetime :expires_at, null: false, index: true
      t.timestamps
      t.index [:key, :value]
    end
  end
end
