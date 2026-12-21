# frozen_string_literal: true

# When a file was written, beside when it arrived.
#
# content_items.written_at is when the file was first written and
# content_versions.written_at when that version was, wherever something
# outside the library knew it: the file's frontmatter, the modified time an
# upload sent, a mirror's git history, an export's manifest. Nil for anything
# written here, and every reader takes `written_at || created_at`, so
# created_at stays when the row arrived and nothing is backdated.
#
# Both are nullable columns, which PostgreSQL adds without rewriting the
# table.
class AddWrittenAt < ActiveRecord::Migration[8.1]
  def change
    add_column :content_items, :written_at, :datetime
    add_column :content_versions, :written_at, :datetime
  end
end
