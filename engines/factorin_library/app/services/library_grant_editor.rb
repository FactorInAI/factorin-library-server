# Changes the folders one member holds a role on. It is the folder half of a
# form a host draws for a member, and the form is the whole list: each row is
# a folder and the role on it, so a grant whose folder is not posted is
# removed, one whose role changed is updated, and a new folder is added, all
# in one save.
#
# The rows are the shape a form posts them in, and LibraryGrantEditor.rows
# reads any form that posts that shape, an invitation's folders included.
#
# A grant only ever raises a member's role (EffectiveRole), so nothing here
# compares it with their library role: a grant below it is harmless and
# simply changes nothing.
class LibraryGrantEditor
  include ActiveModel::Model

  # What a folder is given when its row names no role.
  DEFAULT_ROLE = "viewer"

  # The posted rows as [{"folder_id", "role"}], in the order they were drawn:
  # a row with no folder is dropped, a row with no role takes DEFAULT_ROLE,
  # and a folder named twice keeps its last row. Accepts the form's
  # index-keyed hash or a plain list.
  def self.rows(posted)
    list = posted.respond_to?(:values) ? posted.values : Array(posted)
    rows = list.filter_map do |row|
      row = row.to_h.stringify_keys
      folder_id = row["folder_id"].to_s.presence
      {"folder_id" => folder_id, "role" => row["role"].to_s.presence || DEFAULT_ROLE} if folder_id
    end
    rows.reverse.uniq { it["folder_id"] }.reverse
  end

  attr_accessor :membership

  validate :roles_are_grantable
  validate :folders_belong_to_library

  def library = membership.library

  # The grants the member holds now, by path.
  def held = @held ||= membership.library_grants.includes(:folder).sort_by { it.folder.path.downcase }

  # What the form draws: the posted rows after a refused save, else what the
  # member holds.
  def grants = @grants || held.map { {"folder_id" => it.folder_id, "role" => it.role} }

  def grants=(posted)
    @grants = self.class.rows(posted)
  end

  def save
    return false unless valid?

    wanted = grants.to_h { [it["folder_id"], it["role"]] }
    LibraryGrant.transaction do
      held.each do |grant|
        role = wanted.delete(grant.folder_id)
        if role.nil?
          grant.destroy!
        elsif role != grant.role
          grant.update!(role: role)
        end
      end
      wanted.each { |folder_id, role| membership.library_grants.create!(library: library, folder_id: folder_id, role: role) }
    end
    true
  rescue ActiveRecord::RecordInvalid => e
    e.record.errors.each { |error| errors.add(:base, error.full_message) }
    false
  end

  private

  def roles_are_grantable
    errors.add(:base, :role_invalid) unless grants.all? { LibraryRole::GRANTABLE.include?(it["role"]) }
  end

  def folders_belong_to_library
    ids = grants.map { it["folder_id"] }
    errors.add(:base, :folder_invalid) unless library.folders.active.where(id: ids).count == ids.size
  end
end
