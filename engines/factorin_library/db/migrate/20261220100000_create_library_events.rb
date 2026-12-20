# frozen_string_literal: true

# What happens in a library that writes no version of a file, for its activity
# feed (LibraryEvent): a file, a folder or a skill archived, brought back,
# moved or renamed, and a mirror brought to another commit. One row each, with
# who did it and the surface it came through, as a version carries them, and
# for a move or a rename the path it had and the path it took.
#
# The foreign keys are made with the table, while it is certain to be empty,
# so no row is validated with the tables they point at locked.
class CreateLibraryEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :library_events, id: :uuid do |t|
      t.datetime :created_at, null: false, default: -> { "CURRENT_TIMESTAMP" }
      t.uuid :library_id, null: false
      t.uuid :content_item_id
      t.uuid :folder_id
      t.uuid :user_id
      t.string :action, null: false
      t.string :source, null: false
      t.text :from_path
      t.text :to_path
      t.foreign_key :libraries, on_delete: :cascade, name: "fk_library_events_library"
      t.foreign_key :content_items, on_delete: :cascade, name: "fk_library_events_content_item"
      t.foreign_key :folders, on_delete: :cascade, name: "fk_library_events_folder"
      t.foreign_key :users, on_delete: :nullify, name: "fk_library_events_user"
    end
    add_index :library_events, [:library_id, :created_at]
    add_index :library_events, :content_item_id
    add_index :library_events, :folder_id
    add_index :library_events, :user_id
    add_check_constraint :library_events, "action IN ('archived', 'restored', 'synced', 'moved', 'renamed')", name: "chk_library_events_action"
    add_check_constraint :library_events,
      "(action IN ('moved', 'renamed')) = (from_path IS NOT NULL AND to_path IS NOT NULL)", name: "chk_library_events_paths"
    add_check_constraint :library_events, "(content_item_id IS NULL) <> (folder_id IS NULL)", name: "chk_library_events_one_subject"
  end
end
