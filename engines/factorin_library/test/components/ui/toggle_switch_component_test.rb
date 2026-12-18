# frozen_string_literal: true

require "test_helper"

module Ui
  # One shape for every on/off switch in the app. These are the rules it holds
  # to, including the one that makes it a link instead of a form.
  class ToggleSwitchComponentTest < ViewComponent::TestCase
    def switch(**overrides)
      defaults = {url: "/mirror/auto_sync", checked: false, label: "Sync nightly"}
      Ui::ToggleSwitchComponent.new(**defaults.merge(overrides))
    end

    test "it PATCHes, and it is a link so it can sit inside another form" do
      render_inline switch

      assert_selector "a[href='/mirror/auto_sync'][data-turbo-method='patch']"
      assert_selector "form", count: 0
    end

    test "the switch says which way it is set, in the markup as well as the paint" do
      render_inline switch(checked: true)
      assert_selector "a[role=switch][aria-checked=true].bg-primary"
      assert_selector "span.translate-x-5"

      render_inline switch(checked: false)
      assert_selector "a[role=switch][aria-checked=false][class*='bg-muted-foreground/50']"
      assert_selector "span.translate-x-0"
    end

    # A setting endpoint is told the value it does not have; a toggle endpoint
    # is told nothing, because flipping is the whole request.
    test "a named param rides in the query, flipped" do
      render_inline switch(param: :auto_sync, checked: false)
      assert_selector "a[href='/mirror/auto_sync?auto_sync=true']"

      render_inline switch(param: :auto_sync, checked: true)
      assert_selector "a[href='/mirror/auto_sync?auto_sync=false']"

      render_inline switch(url: "/settings?scope=account", param: :dark, checked: true)
      assert_selector "a[href='/settings?scope=account&dark=false']"
    end

    test "without a param the url is left exactly as the caller wrote it" do
      render_inline switch(url: "/mirror/auto_sync")
      assert_selector "a[href='/mirror/auto_sync']"
    end

    test "it is labeled for a screen reader whether or not the caller says how" do
      render_inline switch
      assert_selector "a[aria-label='Toggle sync nightly']"

      render_inline switch(aria_label: "Keep this mirror current")
      assert_selector "a[aria-label='Keep this mirror current']"
    end

    test "a confirm is asked only when the caller wants one" do
      render_inline switch
      assert_selector "a[data-turbo-confirm]", count: 0

      render_inline switch(confirm: "Sure?")
      assert_selector "a[data-turbo-confirm='Sure?']"
    end

    # ── Wired as a field ─────────────────────────────────────────────────
    #
    # Where there is no record to PATCH yet, the switch is a real checkbox in
    # the form it sits in — same object to look at, saved when that form is.

    def field_switch(checked: false, **overrides)
      source = GitSource.new(source: "github", auto_sync: checked)
      form = nil
      vc_test_controller.view_context.fields_for(:git_source, source) { |f| form = f }
      defaults = {form: form, field: :auto_sync, checked: checked, label: "Sync nightly"}
      Ui::ToggleSwitchComponent.new(**defaults.merge(overrides))
    end

    test "a field switch posts as a checkbox under the form's own name" do
      render_inline field_switch

      assert_selector "input[type=checkbox][name='git_source[auto_sync]'][role=switch]", visible: :all
      # The unchecked value Rails pairs it with, so turning it off is a save
      # that says so rather than a key that goes missing.
      assert_selector "input[type=hidden][name='git_source[auto_sync]'][value='0']", visible: :all
      assert_selector "a", count: 0
    end

    test "a field switch carries its state on the input, not baked into the paint" do
      render_inline field_switch(checked: true)
      assert_selector "input[type=checkbox][checked]", visible: :all

      render_inline field_switch(checked: false)
      assert_selector "input[type=checkbox][checked]", count: 0, visible: :all
    end

    # The browser owns the state, so the track and knob follow :checked in CSS
    # and the switch moves under the finger rather than after a round trip.
    test "a field switch paints from the checkbox rather than from the server" do
      render_inline field_switch(checked: false)

      # Matched as substrings: Nokogiri's CSS parser will not read a class name
      # with brackets and colons in it, escaped or otherwise.
      assert_selector "span[class*='has-[:checked]:bg-primary']"
      assert_selector "span[class*='peer-checked:translate-x-5']"
      assert_selector "input[class~='peer']", visible: :all
    end

    test "the words are inside the label, so they are part of the hit area" do
      render_inline field_switch
      assert_selector "label", text: "Sync nightly"
    end

    test "it refuses to be wired two ways at once, or none" do
      assert_raises(ArgumentError) { Ui::ToggleSwitchComponent.new(checked: false, label: "x") }
      assert_raises(ArgumentError) do
        field_switch(url: "/somewhere")
      end
      assert_raises(ArgumentError) do
        Ui::ToggleSwitchComponent.new(checked: false, label: "x", url: "/somewhere", disabled: true)
      end
    end
  end

  # A setting shown and not changed from here: set in an Edit form, or not
  # offered at all.
  class ToggleSwitchDisabledTest < ViewComponent::TestCase
    test "a disabled switch says its state, and is neither a link nor a field" do
      render_inline Ui::ToggleSwitchComponent.new(checked: true, label: "Sync nightly", disabled: true)

      assert_selector "span[role=switch][aria-checked=true][aria-disabled=true]"
      assert_selector "a", count: 0
      assert_selector "input", count: 0, visible: :all
      assert_text "Sync nightly"
    end
  end
end
