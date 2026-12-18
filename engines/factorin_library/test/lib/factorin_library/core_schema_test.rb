# frozen_string_literal: true

require "test_helper"
require "factorin_library/core_schema"

# The core's schema contract, in every host: this host's core tables are what
# the engine's migrations build, less what the host declares as its own
# (FactorinLibrary.config.core_schema_additions), and adopting the baseline
# refuses a database that is not, naming the difference. Every change below is
# made inside the test's transaction and undone with it.
class FactorinLibrary::CoreSchemaTest < ActiveSupport::TestCase
  BASELINE = FactorinLibrary::CoreSchema::BASELINE

  test "this host's core tables are what the engine's migrations build, less its declared additions" do
    problems = differences

    assert_empty problems, "this host's core tables part from the engine's migrations:\n#{problems.join("\n")}"
  end

  test "the baseline builds every core table" do
    built = FactorinLibrary::CoreSchema.probe(connection, through: BASELINE)

    assert_equal FactorinLibrary::CoreSchema::TABLES.sort, built.keys.sort
    refute connection.select_value("SELECT 1 FROM pg_namespace WHERE nspname = #{connection.quote(FactorinLibrary::CoreSchema::PROBE)}"),
      "the scratch schema is dropped"
  end

  test "adopting refuses a dropped index, names it and records nothing" do
    forget_baseline
    connection.remove_index :folders, name: "index_folders_on_parent_id"

    error = assert_raises(FactorinLibrary::CoreSchema::Mismatch) { adopt! }

    assert_includes error.message, "folders: index index_folders_on_parent_id is missing"
    refute FactorinLibrary::CoreSchema.recorded?(connection, BASELINE)
  end

  test "a changed default, a dropped constraint and an undeclared column are each named" do
    connection.change_column_default :library_memberships, :role, from: "member", to: "viewer"
    connection.remove_check_constraint :folders, name: "chk_folders_kind"
    connection.add_column :content_items, :color, :string

    problems = differences

    assert problems.any? { it.start_with?("library_memberships.role is ") && it.include?("'viewer'") }, problems.join("\n")
    assert problems.any? { it.start_with?("folders: constraint chk_folders_kind is missing") }, problems.join("\n")
    assert_includes problems, "content_items.color is not the core's, and not declared as the host's"
  end

  test "a host's declared column, and the index on it, are its own" do
    connection.add_column :content_items, :color, :string
    connection.add_index :content_items, :color, name: "index_content_items_on_color"

    columns = additions[:columns].transform_keys(&:to_s)
    columns = columns.merge("content_items" => [*columns["content_items"], "color"])

    assert_empty differences(columns:)
  end

  # Two values, as a one-value IN is folded to a plain `=` when parsed and so
  # never takes the array spelling that differs.
  test "a check is compared as PostgreSQL settles it, however it was written" do
    connection.remove_check_constraint :folders, name: "chk_folders_kind"
    connection.execute(<<~SQL)
      ALTER TABLE folders ADD CONSTRAINT chk_folders_kind
      CHECK (((kind)::text = ANY (ARRAY[('skill'::character varying)::text, ('probe'::character varying)::text])))
    SQL
    definition = FactorinLibrary::CoreSchema.shape(connection, connection.current_schema, %w[folders])
      .dig("folders", :constraints, "chk_folders_kind", 0)
    connection.remove_check_constraint :folders, name: "chk_folders_kind"
    connection.execute("ALTER TABLE folders ADD CONSTRAINT chk_folders_kind CHECK (kind IN ('skill', 'probe'))")

    assert_equal definition, FactorinLibrary::CoreSchema.shape(connection, connection.current_schema, %w[folders])
      .dig("folders", :constraints, "chk_folders_kind", 0)
  end

  test "with no difference, adopting records the baseline" do
    forget_baseline

    assert_equal :adopted, adopt!
    assert FactorinLibrary::CoreSchema.recorded?(connection, BASELINE)
    assert_equal :already, adopt!
  end

  test "the baseline will not build over core tables nobody adopted" do
    forget_baseline

    error = assert_raises(FactorinLibrary::CoreSchema::Mismatch) { run_baseline }

    assert_includes error.message, "adopts the baseline"
  end

  test "the baseline gives way to an adoption earlier in the same run" do
    assert FactorinLibrary::CoreSchema.recorded?(connection, BASELINE)

    run_baseline

    # The migrator records it again as the baseline finishes.
    refute FactorinLibrary::CoreSchema.recorded?(connection, BASELINE)
  end

  private

  def connection = ActiveRecord::Base.connection

  def additions = FactorinLibrary.config.core_schema_additions

  def differences(columns: additions[:columns], constraints: additions[:constraints])
    FactorinLibrary::CoreSchema.differences(connection, columns:, constraints:)
  end

  # A database is adopted as the baseline left it, and this one has run the
  # migrations after it, so the columns those add to a core table stand
  # beside the host's own here.
  def adopt!
    columns = additions[:columns].transform_keys(&:to_s).merge(columns_since_baseline) { |_table, own, since| own + since }
    FactorinLibrary::CoreSchema.adopt!(connection, columns:, constraints: additions[:constraints])
  end

  def columns_since_baseline
    baseline = FactorinLibrary::CoreSchema.probe(connection, through: BASELINE)
    FactorinLibrary::CoreSchema.probe(connection, through: nil).slice(*baseline.keys).to_h do |table, parts|
      [table, parts[:columns].keys - baseline[table][:columns].keys]
    end
  end

  def forget_baseline = FactorinLibrary::CoreSchema.forget(connection, BASELINE)

  def run_baseline
    baseline = FactorinLibrary::CoreSchema.migrations(through: BASELINE).last
    ActiveRecord::Migration.suppress_messages { baseline.exec_migration(connection, :up) }
  end
end
