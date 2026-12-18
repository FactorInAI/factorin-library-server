require "test_helper"

# What this server says when a library is closed to writes: nothing fills
# the read-only page's notice, and the page gives the
# configured reason (FactorinLibrary.config.closed_library_message).
class ReadOnlyPageTest < ActionDispatch::IntegrationTest
  module Closed
    mattr_accessor :ids, default: []

    def read_only? = Closed.ids.include?(id) || super
  end
  Library.prepend(Closed) unless Library <= Closed

  setup do
    @admin = create_user!("closer")
    @library = create_library!(name: "Shut", owner: @admin)
    Closed.ids = [@library.id]
    sign_in @admin
  end

  teardown { Closed.ids = [] }

  test "a new form is replaced by the closed library's reason" do
    get library_root_path(@library.slug, kind: "note", mode: :new, form: :create)

    assert_response :forbidden
    assert_select "title", text: /This library is read-only/
    assert_includes response.body, FactorinLibrary.config.closed_library_message.call(@library).to_s.upcase_first
    assert_select "input[name='note[name]']", count: 0
  end
end
