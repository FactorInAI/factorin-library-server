# frozen_string_literal: true

# What a host adds to one person's row of the People list
# (Members::ListComponent#member_badges, #member_columns): its content, for
# the membership it is given, and for a column the header it stands under.
class Members::MemberSlotComponent < FactorinLibrary::Component
  def initialize(membership:, column: nil)
    @membership = membership
    @column = column
  end

  attr_reader :membership, :column

  def call = content
end
