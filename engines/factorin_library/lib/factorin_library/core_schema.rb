# frozen_string_literal: true

module FactorinLibrary
  # The library core's schema contract: what the engine's migrations
  # (db/migrate in this engine) build, held against a host's own tables.
  #
  #   FactorinLibrary::CoreSchema.differences(connection)
  #   # => [] or ["folders: index index_folders_on_parent_id is missing", ...]
  #
  # The contract is not written down twice. The engine's migrations are run
  # into a scratch PostgreSQL schema inside the current transaction (with a
  # stand-in users table, the one table of the host's the core points at),
  # the catalog of what they built is read, and the scratch schema is
  # dropped. Then each core table is read from the host's own schema and
  # compared: every column's type, nullability and default, and every index,
  # foreign key, primary key, unique and check constraint by name and
  # definition. A NOT NULL constraint's name, which PostgreSQL 18 records, is
  # not compared: nullability is.
  #
  # A host's own columns, indexes and constraints on a core table are left
  # out where it declares them (Configuration#core_schema_additions, passed
  # in as `columns:` and `constraints:`); anything else the engine does not
  # build is named as a difference, so a new one is a decision rather than
  # drift.
  #
  # adopt! is how a database that built the core tables before the engine's
  # baseline existed takes it on: a host's migration ahead of the baseline
  # calls it, and it records the baseline version only once there is no
  # difference. It never marks a version run without checking.
  #
  # Not part of the autoloaded engine: a migration or a test requires this
  # file itself.
  module CoreSchema
    # The engine's first migration, which builds every core table.
    BASELINE = 20261128000000

    # The tables the baseline builds.
    TABLES = %w[
      libraries library_memberships library_invitations library_slug_redirects
      library_grants folders content_items content_versions content_requirements
      content_links content_search_documents note_indexes prompt_indexes
      attachment_indexes skill_indexes git_sources skill_versions
    ].freeze

    MIGRATIONS = File.expand_path("../../db/migrate", __dir__)

    PROBE = "factorin_library_core_probe"

    # The scratch table a check constraint is settled on (see settle_checks!).
    SETTLE = "factorin_library_core_check"

    # The host's table every user_id column points at, as the probe stands it
    # in: a uuid id is all the core asks of it.
    HOST_TABLES = %w[users].freeze

    # Raised when the host's tables are not what the engine's migrations
    # build, naming each difference.
    class Mismatch < StandardError; end

    module_function

    # Holds an existing database to the baseline and then records it, or
    # raises Mismatch naming every difference. A database with none of the
    # core tables has nothing to adopt: the baseline builds them, and this
    # records nothing. Answers :adopted, :already or :nothing.
    def adopt!(connection, columns: {}, constraints: {})
      return :already if recorded?(connection, BASELINE)

      present = TABLES.select { connection.table_exists?(it) }
      return :nothing if present.empty?

      problems = differences(connection, columns:, constraints:, through: BASELINE)
      if problems.any?
        heading = "The library core's tables are not the engine's baseline (#{BASELINE}), so it is not recorded. " \
          "Fix each difference in a migration ahead of the adoption:"
        raise Mismatch, [heading, *problems.map { "  - #{it}" }].join("\n")
      end

      record(connection, BASELINE)
      :adopted
    end

    # Gives a database that recorded the baseline's version, or adopts it,
    # without having everything the baseline builds what it lacks: when a
    # folder or a file was archived, an invitation, a former slug, a file's
    # links and its search document. The baseline does not run on such a
    # database, so a host's migration calls this.
    #
    # Every step is skipped where it is already done, so on a database the
    # baseline built this changes nothing. The definitions are the
    # baseline's
    # (engines/factorin_library/db/migrate/20261128000000_create_library_core.rb),
    # and CoreSchemaTest holds the result to it.
    def complete!(migration)
      migration.add_column :folders, :archived_at, :datetime unless migration.column_exists?(:folders, :archived_at)
      migration.add_column :content_items, :archived_at, :datetime unless migration.column_exists?(:content_items, :archived_at)

      unless migration.table_exists?(:library_invitations)
        migration.create_table :library_invitations, id: :uuid do |t|
          t.timestamps
          t.uuid :library_id, null: false
          t.uuid :invited_by_id
          t.string :token, null: false
          t.string :name, null: false
          t.string :email, null: false
          t.string :role, null: false, default: "member"
          t.jsonb :folder_grants, null: false, default: []
        end
        migration.add_index :library_invitations, :token, unique: true
        migration.add_index :library_invitations, [:library_id, :email], unique: true
        migration.add_index :library_invitations, :invited_by_id
        migration.add_foreign_key :library_invitations, :libraries, on_delete: :cascade
        migration.add_foreign_key :library_invitations, :users, column: :invited_by_id, on_delete: :nullify
        migration.add_check_constraint :library_invitations, "role IN ('custom', 'viewer', 'editor', 'member', 'admin')", name: "chk_library_invitations_role"
      end

      unless migration.table_exists?(:library_slug_redirects)
        migration.create_table :library_slug_redirects, id: :uuid do |t|
          t.timestamps
          t.uuid :library_id, null: false
          t.string :slug, null: false
        end
        migration.add_index :library_slug_redirects, "lower((slug)::text)", unique: true, name: "index_library_slug_redirects_on_lower_slug"
        migration.add_index :library_slug_redirects, :library_id
        migration.add_foreign_key :library_slug_redirects, :libraries, on_delete: :cascade
      end

      unless migration.table_exists?(:content_links)
        migration.create_table :content_links, id: :uuid do |t|
          t.timestamps
          t.uuid :library_id, null: false
          t.uuid :source_id, null: false
          t.uuid :target_item_id
          t.uuid :target_folder_id
          t.text :reference, null: false
        end
        migration.add_index :content_links, "source_id, md5(reference)", unique: true, name: "idx_content_links_source_reference_uq"
        migration.add_index :content_links, :target_item_id, name: "idx_content_links_target_item"
        migration.add_index :content_links, :target_folder_id, name: "idx_content_links_target_folder"
        migration.add_index :content_links, :library_id, where: "target_item_id IS NULL AND target_folder_id IS NULL",
          name: "idx_content_links_unresolved"
        migration.add_foreign_key :content_links, :libraries, on_delete: :cascade, name: "fk_content_links_library"
        migration.add_foreign_key :content_links, :content_items, column: :source_id, on_delete: :cascade, name: "fk_content_links_source"
        migration.add_foreign_key :content_links, :content_items, column: :target_item_id, on_delete: :nullify, name: "fk_content_links_target_item"
        migration.add_foreign_key :content_links, :folders, column: :target_folder_id, on_delete: :nullify, name: "fk_content_links_target_folder"
        migration.add_check_constraint :content_links, "target_item_id IS NULL OR target_folder_id IS NULL", name: "chk_content_links_one_target"
      end

      unless migration.table_exists?(:content_search_documents)
        search_vector = [
          "setweight(to_tsvector('english'::regconfig, translate(name::text, '._-/', '    ')), 'A')",
          "setweight(to_tsvector('english'::regconfig, body), 'B')",
          "setweight(jsonb_to_tsvector('english'::regconfig, frontmatter, '[\"string\", \"numeric\"]'::jsonb), 'C')"
        ].join(" || ")
        migration.create_table :content_search_documents, id: :uuid do |t|
          t.timestamps
          t.uuid :library_id, null: false
          t.uuid :content_item_id, null: false
          t.string :name, null: false
          t.text :body, null: false, default: ""
          t.jsonb :frontmatter, null: false, default: {}
          t.virtual :search_vector, type: :tsvector, as: search_vector, stored: true
        end
        migration.add_index :content_search_documents, :content_item_id, unique: true, name: "idx_content_search_documents_item_uq"
        migration.add_index :content_search_documents, :library_id, name: "idx_content_search_documents_library"
        migration.add_index :content_search_documents, :search_vector, using: :gin, name: "idx_content_search_documents_vector"
        migration.add_foreign_key :content_search_documents, :libraries, on_delete: :cascade, name: "fk_content_search_documents_library"
        migration.add_foreign_key :content_search_documents, :content_items, on_delete: :cascade, name: "fk_content_search_documents_item"
      end
    end

    # Undoes adopt!: forgets the baseline version and touches no table.
    def disown!(connection)
      forget(connection, BASELINE)
    end

    # Called by the baseline migration when it finds the core tables already
    # there. That is only right when a host's adoption checked them and
    # recorded the baseline earlier in this same run of the migrations; the
    # migrator listed the baseline as pending before that and records it
    # again as the baseline finishes, so the adoption's row gives way to its
    # own. Anything else is a database that never adopted the baseline.
    def adopted!(migration)
      connection = migration.connection
      version = migration.version.to_s
      unless recorded?(connection, version)
        raise Mismatch, "The library core's tables already exist, so #{migration.name} cannot build them. " \
          "A database that built them first adopts the baseline in a migration of its own ahead of it, " \
          "with FactorinLibrary::CoreSchema.adopt!, which checks them and records #{version}."
      end

      forget(connection, version)
      migration.say "the core tables were adopted: checked against this baseline and kept as they are"
    end

    # Every way the host's core tables part from what the engine's
    # migrations (up to and including `through`, all of them by default)
    # build, as sentences naming the table and the column, index or
    # constraint. Empty when they agree.
    def differences(connection, columns: {}, constraints: {}, through: nil)
      expected = probe(connection, through:)
      actual = shape(connection, connection.current_schema, expected.keys)
      compare(expected, actual, columns: columns.transform_keys(&:to_s), constraints: constraints.transform_keys(&:to_s))
    end

    def recorded?(connection, version)
      connection.select_value("SELECT 1 FROM #{versions_table(connection)} WHERE version = #{connection.quote(version.to_s)}").present?
    end

    def record(connection, version)
      connection.execute("INSERT INTO #{versions_table(connection)} (version) VALUES (#{connection.quote(version.to_s)})")
    end

    def forget(connection, version)
      connection.execute("DELETE FROM #{versions_table(connection)} WHERE version = #{connection.quote(version.to_s)}")
    end

    def versions_table(connection) = connection.quote_table_name(ActiveRecord::Base.schema_migrations_table_name)

    # The engine's migrations, each loaded once, in order.
    def migrations(through: nil)
      ActiveRecord::MigrationContext.new([MIGRATIONS]).migrations
        .select { through.nil? || it.version <= through.to_i }
        .map do |proxy|
          load proxy.filename unless Object.const_defined?(proxy.name, false)
          proxy.name.constantize.new(proxy.name, proxy.version)
        end
    end

    # What the engine's migrations build, read back from a scratch schema.
    # Inside a savepoint, so a failure leaves nothing behind, and the search
    # path and the scratch schema are put back and dropped on the way out.
    def probe(connection, through:)
      connection.transaction(requires_new: true) do
        path = connection.select_value("SHOW search_path")
        connection.execute("CREATE SCHEMA #{PROBE}")
        connection.execute("SET LOCAL search_path TO #{PROBE}")
        HOST_TABLES.each { connection.execute("CREATE TABLE #{it} (id uuid PRIMARY KEY)") }
        ActiveRecord::Migration.suppress_messages do
          migrations(through:).each { it.exec_migration(connection, :up) }
        end
        built = shape(connection, PROBE)
        HOST_TABLES.each { built.delete(it) }
        connection.execute("SET LOCAL search_path TO #{path}")
        connection.execute("DROP SCHEMA #{PROBE} CASCADE")
        built
      end
    end

    # Each table in the schema (or those named): its columns, its indexes
    # that back no constraint, and its constraints but NOT NULL, each index
    # and constraint with the columns it touches.
    def shape(connection, schema, tables = nil)
      where = "n.nspname = #{connection.quote(schema)}"
      where += " AND t.relname IN (#{tables.map { connection.quote(it) }.join(", ")})" if tables&.any?
      result = Hash.new { |hash, table| hash[table] = {columns: {}, indexes: {}, constraints: {}} }

      connection.select_rows(<<~SQL).each do |table, column, type, nullable, default|
        SELECT t.relname, a.attname, format_type(a.atttypid, a.atttypmod),
          CASE WHEN a.attnotnull THEN 'NOT NULL' ELSE 'NULL' END,
          pg_get_expr(d.adbin, d.adrelid)
        FROM pg_attribute a
        JOIN pg_class t ON t.oid = a.attrelid
        JOIN pg_namespace n ON n.oid = t.relnamespace
        LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
        WHERE #{where} AND t.relkind IN ('r', 'p') AND a.attnum > 0 AND NOT a.attisdropped
      SQL
        result[table][:columns][column] = [type, nullable, default && unqualified(default, schema)].compact.join(" ")
      end

      connection.select_rows(<<~SQL).each do |table, name, definition, touched|
        SELECT t.relname, i.relname, pg_get_indexdef(x.indexrelid),
          array_to_string(ARRAY(
            SELECT a.attname FROM pg_attribute a
            WHERE a.attrelid = x.indrelid AND a.attnum > 0 AND (a.attnum = ANY (x.indkey) OR EXISTS (
              SELECT 1 FROM pg_depend dep
              WHERE dep.classid = 'pg_class'::regclass AND dep.objid = x.indexrelid
                AND dep.refobjid = x.indrelid AND dep.refobjsubid = a.attnum))
          ), ',')
        FROM pg_index x
        JOIN pg_class i ON i.oid = x.indexrelid
        JOIN pg_class t ON t.oid = x.indrelid
        JOIN pg_namespace n ON n.oid = t.relnamespace
        WHERE #{where}
          AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = x.indexrelid AND c.conrelid = x.indrelid)
      SQL
        result[table][:indexes][name] = [unqualified(definition, schema), touched.to_s.split(",")]
      end

      connection.select_rows(<<~SQL).each do |table, name, definition, touched|
        SELECT t.relname, c.conname, pg_get_constraintdef(c.oid),
          array_to_string(ARRAY(
            SELECT a.attname FROM pg_attribute a
            WHERE a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey)
          ), ',')
        FROM pg_constraint c
        JOIN pg_class t ON t.oid = c.conrelid
        JOIN pg_namespace n ON n.oid = t.relnamespace
        WHERE #{where} AND c.contype <> 'n'
      SQL
        result[table][:constraints][name] = [definition, touched.to_s.split(",")]
      end

      result.default_proc = nil
      settle_checks!(connection, schema, result)
      result.each_value do |parts|
        parts[:constraints].transform_values! { |definition, touched| [unqualified(definition, schema), touched] }
      end
      result
    end

    # PostgreSQL prints a check constraint the way it was written. A
    # migration's `kind IN ('a', 'b')` reads back as
    # `= ANY ((ARRAY['a'::character varying, ...])::text[])`, and that text,
    # loaded from a dump, reads back as
    # `= ANY (ARRAY[('a'::character varying)::text, ...])`: one check, two
    # spellings, depending on whether a database was migrated or loaded. So
    # each check is put back through the parser, on a scratch copy of its
    # table's columns, until its text stops changing, and compared in that
    # form. The scratch table is rolled back with its savepoint.
    def settle_checks!(connection, schema, result)
      result.each do |table, parts|
        checks = parts[:constraints].select { |_, (definition, _)| definition.start_with?("CHECK ") }
        next if checks.empty?

        connection.transaction(requires_new: true) do
          connection.execute("CREATE TEMPORARY TABLE #{SETTLE} (LIKE #{connection.quote_table_name("#{schema}.#{table}")})")
          checks.each do |name, (definition, touched)|
            parts[:constraints][name] = [settled(connection, definition), touched]
          end
          raise ActiveRecord::Rollback
        end
      end
    end

    def settled(connection, definition)
      4.times do
        connection.execute("ALTER TABLE #{SETTLE} ADD CONSTRAINT #{SETTLE} #{definition}")
        again = connection.select_value(<<~SQL)
          SELECT pg_get_constraintdef(oid) FROM pg_constraint
          WHERE conrelid = 'pg_temp.#{SETTLE}'::regclass AND conname = '#{SETTLE}'
        SQL
        connection.execute("ALTER TABLE #{SETTLE} DROP CONSTRAINT #{SETTLE}")
        return definition if again == definition

        definition = again
      end
      definition
    end

    def compare(expected, actual, columns:, constraints:)
      expected.keys.sort.flat_map do |table|
        next ["#{table} is missing"] unless actual.key?(table)

        want = expected[table]
        have = actual[table]
        added = Array(columns[table]).map(&:to_s)
        own = Array(constraints[table]).map(&:to_s)
        problems = []

        want[:columns].each do |column, shape|
          found = have[:columns][column]
          if found.nil?
            problems << "#{table}.#{column} is missing"
          elsif found != shape
            problems << "#{table}.#{column} is #{found}, not #{shape}"
          end
        end
        (have[:columns].keys - want[:columns].keys - added).sort.each do |column|
          problems << "#{table}.#{column} is not the core's, and not declared as the host's"
        end

        {indexes: "index", constraints: "constraint"}.each do |kind, noun|
          want[kind].each do |name, (definition, _)|
            found, = have[kind][name]
            if found.nil?
              problems << "#{table}: #{noun} #{name} is missing (#{definition})"
            elsif found != definition
              problems << "#{table}: #{noun} #{name} is #{found}, not #{definition}"
            end
          end
          have[kind].each do |name, (definition, touched)|
            next if want[kind].key?(name) || own.include?(name) || touched.intersect?(added)

            problems << "#{table}: #{noun} #{name} is not the core's, and not declared as the host's (#{definition})"
          end
        end

        problems
      end
    end

    # A definition as it reads in its own schema: the catalog names another
    # schema's objects with the schema in front.
    def unqualified(definition, schema)
      definition.gsub(/(?<![\w"])"?#{Regexp.escape(schema)}"?\./, "")
    end
  end
end
