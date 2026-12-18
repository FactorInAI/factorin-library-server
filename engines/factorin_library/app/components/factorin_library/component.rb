# frozen_string_literal: true

module FactorinLibrary
  # The base of every component the engine draws, and of a host's own (a
  # host's base component inherits it). A component builds frame
  # tags and DOM ids itself, since a page is navigated by Turbo frame, and
  # reaches the host's routes as ViewComponent gives every component.
  #
  # A component a host fills (a slot, a hook method) runs a load hook named
  # for itself at the end of its class body, as the models do: see
  # config/initializers/library_host.rb in a host for what it adds.
  class Component < ViewComponent::Base
    include Turbo::FramesHelper

    # A record's DOM id is a pure function of the record, so a component
    # builds it directly rather than through `helpers.`, which needs a view
    # context that exists only at render.
    include ActionView::RecordIdentifier
  end
end
