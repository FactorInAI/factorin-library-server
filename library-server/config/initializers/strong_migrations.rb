# Refuses a migration that would lock a busy table or break the running server
# during a deploy. Migrations up to start_after are marked safe.
StrongMigrations.start_after = 20261210182451

# Timeouts for the migration's own connection: a lock it cannot take quickly
# fails the deploy rather than stalling every request behind it.
StrongMigrations.lock_timeout = 10.seconds
StrongMigrations.statement_timeout = 1.hour

# Analyze tables after indexes are added.
StrongMigrations.auto_analyze = true

StrongMigrations.target_version = 18
