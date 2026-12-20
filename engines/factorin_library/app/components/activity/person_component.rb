# frozen_string_literal: true

# Who an entry of the activity feed is by: their picture and "by Dana".
class Activity::PersonComponent < FactorinLibrary::Component
  def initialize(user:, size: :sm)
    @user = user
    @size = size
  end

  def call
    tag.span(class: "inline-flex min-w-0 items-center gap-1.5") do
      safe_join([
        render(Ui::AvatarComponent.new(user: @user, size: @size)),
        tag.span(t("factorin_library.versions.by", name: helpers.person_name(@user)), class: "truncate")
      ])
    end
  end
end
