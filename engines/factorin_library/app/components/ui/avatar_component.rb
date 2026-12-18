# frozen_string_literal: true

# A small mark with the first letter of a name: a person's, as a circle
# beside "by Ada", or anything else named (a library in the switcher) as a
# rounded square. The library keeps no pictures, so the letter is the
# avatar; it asks nothing of the network.
#
# Usage:
#   <%= render Ui::AvatarComponent.new(user: version.user, size: :sm) %>
#   <%= render Ui::AvatarComponent.new(name: library.name, shape: :square) %>
class Ui::AvatarComponent < FactorinLibrary::Component
  SIZES = {
    xs: "size-4 text-[0.5rem]",
    sm: "size-5 text-[0.625rem]",
    md: "size-6 text-label-sm"
  }.freeze

  SHAPES = {round: "rounded-full", square: "rounded-sm"}.freeze

  # `user` is anything with a name or an email; `name` names it directly.
  def initialize(user: nil, name: nil, size: :sm, shape: :round)
    @user = user
    @name = name
    @size = size
    @shape = shape
  end

  def call
    tag.span(initial,
      class: "#{SIZES.fetch(@size)} #{SHAPES.fetch(@shape)} shrink-0 inline-flex items-center justify-center " \
             "bg-muted font-medium text-muted-foreground",
      title: name, aria: {hidden: true})
  end

  private

  def name = @name.presence || @user.try(:name).presence || @user.try(:email).to_s

  def initial = name.to_s.strip.first.to_s.upcase
end
