# frozen_string_literal: true

module FactorinLibrary
  # Puts a table's columns in a stated order, for a migration: time,
  # references owner outward, attributes, flags last, which a column added
  # later breaks by landing at the end. It changes no column, value, default, constraint,
  # index or foreign key; only where each column sits.
  #
  #   class AddNoteToThings < ActiveRecord::Migration[8.1]
  #     include FactorinLibrary::TableRealigner
  #
  #     def up
  #       add_column :things, :note, :string
  #       realign "things", %w[id created_at updated_at owner_id name note is_enabled]
  #     end
  #   end
  #
  # PostgreSQL cannot move a column, so the table is rebuilt: the old one is
  # renamed aside, a new one is created under the table's own name with the
  # columns in order, every row is copied across and counted, and then the old
  # one is dropped and its primary key, constraints, indexes and foreign keys
  # (both its own and those pointing at it) are recreated from the catalog,
  # under the names they already had. On PostgreSQL 18 a NOT NULL constraint
  # has a name too, and it keeps it. A sequence behind a bigint id moves to the
  # new table before the old one is dropped, so it continues where it was.
  #
  # It holds an exclusive lock on the table and on the tables whose foreign
  # keys point at it until the migration's transaction commits, and a failure
  # anywhere leaves the table as it was.
  #
  # A migration of the engine's or a host's may use it. Not part of the
  # autoloaded engine: a migration requires this file itself
  # (require "factorin_library/table_realigner").
  module TableRealigner
    private

    def realign(table, order)
      oid = select_value("SELECT #{quote(table)}::regclass::oid").to_i
      columns = column_definitions(oid)
      missing = order - columns.keys
      raise "#{table} has no #{missing.join(", ")}" if missing.any?

      # A column no migration here creates (one a branch deployed to staging
      # added) is kept, after the rest, in the order it had.
      unknown = columns.keys - order
      say "#{table}: keeping #{unknown.join(", ")} last" if unknown.any?
      order += unknown
      return if columns.keys == order

      own = constraints("conrelid = #{oid} AND contype <> 'n'")
      inbound = constraints("confrelid = #{oid} AND conrelid <> #{oid} AND contype = 'f'")
      indexes = select_values(<<~SQL)
        SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i
        WHERE i.indrelid = #{oid}
          AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = i.indexrelid AND c.conrelid = #{oid})
        ORDER BY i.indexrelid
      SQL
      sequences = select_rows(<<~SQL)
        SELECT s.relname, a.attname FROM pg_depend d
        JOIN pg_class s ON s.oid = d.objid AND s.relkind = 'S'
        JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
        WHERE d.refobjid = #{oid} AND d.deptype IN ('a', 'i')
      SQL
      rows = select_value("SELECT count(*) FROM #{quote_table_name(table)}").to_i

      inbound.each { |from, name, _| execute "ALTER TABLE #{from} DROP CONSTRAINT #{quote_column_name(name)}" }

      aside = "#{table}__realign"
      execute "ALTER TABLE #{quote_table_name(table)} RENAME TO #{quote_table_name(aside)}"
      execute "CREATE TABLE #{quote_table_name(table)} (#{order.map { columns[it] }.join(", ")})"
      list = order.map { quote_column_name(it) }.join(", ")
      execute "INSERT INTO #{quote_table_name(table)} (#{list}) SELECT #{list} FROM #{quote_table_name(aside)}"
      copied = select_value("SELECT count(*) FROM #{quote_table_name(table)}").to_i
      raise "#{table}: copied #{copied} of #{rows} rows" unless copied == rows

      sequences.each do |sequence, column|
        execute "ALTER SEQUENCE #{quote_table_name(sequence)} OWNED BY #{quote_table_name(table)}.#{quote_column_name(column)}"
      end
      execute "DROP TABLE #{quote_table_name(aside)}"

      own.sort_by { |_, _, definition| definition.start_with?("PRIMARY KEY") ? 0 : 1 }.each do |_, name, definition|
        execute "ALTER TABLE #{quote_table_name(table)} ADD CONSTRAINT #{quote_column_name(name)} #{as_written(definition)}"
      end
      indexes.each { execute as_written(it) }
      inbound.each do |from, name, definition|
        execute "ALTER TABLE #{from} ADD CONSTRAINT #{quote_column_name(name)} #{definition}"
      end
      execute "ANALYZE #{quote_table_name(table)}"
    end

    # Each column's definition as the catalog has it: type, default, and NOT
    # NULL under its own name where the server names one (PostgreSQL 18).
    def column_definitions(oid)
      rows = select_rows(<<~SQL)
        SELECT a.attname, format_type(a.atttypid, a.atttypmod),
          pg_get_expr(d.adbin, d.adrelid),
          a.attnotnull,
          (SELECT c.conname FROM pg_constraint c
            WHERE c.conrelid = a.attrelid AND c.contype = 'n' AND c.conkey = ARRAY[a.attnum])
        FROM pg_attribute a
        LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
        WHERE a.attrelid = #{oid} AND a.attnum > 0 AND NOT a.attisdropped
        ORDER BY a.attnum
      SQL
      rows.to_h do |name, type, default, not_null, not_null_name|
        definition = [quote_column_name(name), type]
        definition << "DEFAULT #{default}" if default
        definition << "CONSTRAINT #{quote_column_name(not_null_name)}" if not_null_name
        definition << "NOT NULL" if ActiveModel::Type::Boolean.new.cast(not_null)
        [name, definition.join(" ")]
      end
    end

    # A CHECK or an index predicate written `role IN ('viewer', 'admin')` is
    # stored, and given back by the catalog, as `(role)::text = ANY
    # ((ARRAY['viewer'::character varying, …])::text[])`. Fed back in, that
    # parses to a different tree, which PostgreSQL 18 prints differently again:
    # the same rule, a changed dump. So the list goes back in as the IN it was
    # written as.
    def as_written(definition)
      definition.gsub(/\(\((\w+)\)::text = ANY \(\(ARRAY\[([^\]]*)\]\)::text\[\]\)\)/) do
        "(#{$1} IN (#{$2.gsub("::character varying", "")}))"
      end
    end

    # [table, name, definition] for each constraint matching the condition,
    # leaving out the copies PostgreSQL keeps on a partition of a partitioned
    # table: recreating the parent's makes them again.
    def constraints(condition)
      select_rows(<<~SQL)
        SELECT conrelid::regclass::text, conname, pg_get_constraintdef(oid)
        FROM pg_constraint
        WHERE #{condition} AND conparentid = 0
        ORDER BY conname
      SQL
    end
  end
end
