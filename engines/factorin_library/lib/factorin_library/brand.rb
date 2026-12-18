# frozen_string_literal: true

module FactorinLibrary
  # The brand in the registers the library itself speaks: the name in prose,
  # and the machine names an MCP server reports. A host's own brand (its
  # hostnames, its email addresses) is the host's.
  #
  # The brand has three registers and one rule each, because the same letters
  # do three different jobs:
  #
  #   factor.in   the marketing URL. The dot is load-bearing there and only
  #               there: it is a real domain, not a styling.
  #   FactorIn    the name in prose. Every label, message, heading, email and
  #               doc. The capital I is what carries "In" through a sentence;
  #               a dot does not survive one (LinkedIn, same construction).
  #   factorin    machine strings: package names, this namespace, handles.
  module Brand
    # The name without the environment, for what is only ever about the
    # product.
    PRODUCT_NAME = "FactorIn"

    # The prose register, so nothing a person reads spells the brand for
    # itself. It names the environment outside production, so a person with
    # two servers connected never mistakes one for the other.
    NAME = case Rails.env.to_s
    when "production" then PRODUCT_NAME
    when "development", "test" then "#{PRODUCT_NAME} Dev"
    else "#{PRODUCT_NAME} #{Rails.env.to_s.capitalize}"
    end

    # What a client calls the MCP server in its own list of servers, and the
    # middle of every tool name it reports: Claude namespaces a tool as
    # "mcp__<server>__<tool>". One string, so a host that strips the prefix to
    # show a tool's bare name strips the one the server reports.
    MCP_SERVER_NAME = "factorin"

    # The namespace every MCP tool is named with (FactorinLibrary::Tool
    # .namespaced_tool_name).
    #
    # A model chooses a tool by reading its name and description against what
    # the person asked for, alongside whatever its host already offers. An AI
    # app may ship a Library of its own, the same idea of persistent
    # searchable files, so a tool called library_write argues for the word
    # against the product that owns the window it renders in. A brand
    # namespace cannot lose that argument.
    #
    # The word "library" is unaffected everywhere a person reads it. This is
    # the machine register.
    MCP_TOOL_NAMESPACE = "factorin_"

    # The marketing site, in the register where the dot is load-bearing: the
    # MCP `initialize` result's websiteUrl (Mcp::ServerBranding). The same for
    # every host and every environment.
    WEBSITE_URL = "https://factor.in"
  end
end
