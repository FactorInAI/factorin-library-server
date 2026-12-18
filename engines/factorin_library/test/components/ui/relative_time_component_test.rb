# frozen_string_literal: true

require "test_helper"

module Ui
  class RelativeTimeComponentTest < ViewComponent::TestCase
    test "relative in the row, absolute on hover, machine-readable underneath" do
      at = Time.zone.parse("2026-09-17 14:05")
      travel_to(at + 3.hours) { render_inline(Ui::RelativeTimeComponent.new(at: at)) }

      assert_selector "time[datetime='#{at.iso8601}'][title='September 17, 2026 at 14:05']", text: "about 3 hours ago"
    end

    test "says what to say when there is no time yet" do
      render_inline(Ui::RelativeTimeComponent.new(at: nil, empty: "not started"))

      assert_selector "time", text: "not started"
      assert_selector "time:not([datetime])", count: 0, visible: :all
    end

    test "renders nothing with neither a time nor a label" do
      render_inline(Ui::RelativeTimeComponent.new(at: nil))

      assert_no_selector "time"
    end
  end
end
