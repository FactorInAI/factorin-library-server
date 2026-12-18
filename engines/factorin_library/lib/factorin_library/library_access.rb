# frozen_string_literal: true

module FactorinLibrary
  # How a connected agent is expected to reach the library: on demand, a file
  # at a time, for the task actually in front of it.
  #
  # Said because agents do the opposite by default, and we watched them do it.
  # A connected model that finds skills reaches for the behavior it knows from
  # its own client — install them — and one that finds a library reaches for
  # the behavior it knows from a filesystem: enumerate everything first, so it
  # has "the full picture". Both are slow, both copy somebody's personal notes
  # onto a disk they did not choose, and neither was ever necessary: the whole
  # point of the connection is that the library answers questions without
  # being moved.
  #
  # The reasons are stated rather than the rule alone, because a model that
  # knows WHY a constraint exists holds it under pressure and a model handed a
  # bare prohibition argues its way around one. "One copy, so it cannot go
  # stale" is the load-bearing half: an installed skill forks the moment the
  # library's is edited, which is the failure the user would eventually be left
  # debugging.
  #
  # The thresholds that back this up, and the sentences said when one is
  # crossed, live on Mcp::ReadBudget — which is autoloaded, so the environment
  # overrides have been read by the time its constants resolve. This file is
  # required when the engine loads, before a host's .env may have been read,
  # so an ENV.fetch here would honor a real environment variable and silently
  # ignore one set in .env.
  #
  # Sent at initialize by the MCP endpoint (Mcp::Serving), which is where an
  # AI app's agent arrives. Advisory, like everything at initialize — a client
  # may not surface it, and a model mid-loop may ignore it. It is the cheapest
  # layer, not the only one.
  module LibraryAccess
    # Phrased as what the server does, not as orders to the model. Both
    # directories (Anthropic's review criteria, OpenAI's plugin guidelines)
    # refuse text that tells the model how to behave or steers it away from
    # its host's own features, and a server's instructions are read by the
    # same scan as its tool descriptions. The wording does not carry the rule:
    # Mcp::ReadBudget enforces it whatever the text says.
    ON_DEMAND_HINT =
      "The library is served on demand, one file per read, and it is the " \
      "user's personal store: a connection that reads far more than a task " \
      "needs is metered and, past a limit, refused for a while, so a bulk " \
      "copy is not something this server supports. A full export is the " \
      "user's to make from #{Brand::NAME} directly. Skills here are read with " \
      "factorin_read and followed from the library, which holds the one " \
      "current copy."
  end
end
