# frozen_string_literal: true

require "test_helper"

# A toast: its title, icon and how long it stays come from its type, a flash
# hash becomes one, and its link can open a dialog instead of navigating.
class Ui::ToastComponentTest < ViewComponent::TestCase
  test "a notice says so and goes away on its own" do
    render_inline(Ui::ToastComponent.new(message: "Saved", type: :notice))

    assert_selector "aside.toast[role=alert][data-controller=toast][data-toast-dismiss-after-value='2000']"
    assert_selector "h2", text: "Success"
    assert_selector "p", text: "Saved"
    assert_selector "button[data-action='toast#dismiss']"
    assert_selector "svg"
  end

  test "an error stays until it is dismissed" do
    render_inline(Ui::ToastComponent.new(message: "Not saved", type: :error))

    assert_selector "h2", text: "Error"
    assert_no_selector "[data-toast-dismiss-after-value]"
  end

  test "a hash from the flash is a toast, and its link opens the dialog it names" do
    render_inline(Ui::ToastComponent.from_flash("title" => "Upgrade required", "description" => "Choose a plan to keep writing.",
      "icon_name" => "alert", "dismiss_after" => nil,
      "link" => {"text" => "Choose a plan", "url" => "/pricing", "dialog" => "credits:open"}))

    assert_selector "h2", text: "Upgrade required"
    assert_selector ".toast-action a[href='/pricing'][data-controller=dialog-opener][data-dialog-opener-event-value='credits:open']", text: "Choose a plan"
    assert_no_selector "[data-toast-dismiss-after-value]"
  end

  test "a toast that cannot be dismissed draws no close button" do
    render_inline(Ui::ToastComponent.new(message: "Working", type: :info, dismissable: false))

    assert_selector "h2", text: "Notice"
    assert_no_selector "button"
  end
end
