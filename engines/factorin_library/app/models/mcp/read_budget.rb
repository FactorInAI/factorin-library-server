# frozen_string_literal: true

module Mcp
  # How many files one connection has read lately, and what to do about it.
  #
  # The layer that holds where the initialize hint does not. `instructions` is
  # advisory and arrives at turn zero; this arrives in the tool result the model
  # is reading right now, which is where a loop can still be interrupted.
  #
  # Counted per credential rather than per user: two clients connected at once
  # are two agents, each of which should be judged on what it did. Keyed in the
  # cache with a rolling window, so nothing is stored and nothing has to be
  # cleaned up.
  #
  # FAILS OPEN. A missing cache (the test null_store, a store that is down)
  # counts nothing and refuses nothing. The alternative — refusing reads because
  # a counter is unavailable — would break the product to enforce a nudge, which
  # is the wrong way round for a limit whose whole purpose is politeness.
  #
  # A caller the context exempts (ToolContext#read_budget_exempt?) is not
  # counted: a host's own agent, whose reading IS the work and which has no
  # client to copy anything into.
  class ReadBudget
    # How many file reads one connection may make in READ_WINDOW before it is
    # told, and before it is stopped.
    #
    # Tuned to the difference between using a library and copying one. Reading
    # twenty files to answer a question is a thorough agent; reading a hundred
    # is an agent walking a listing, and by then nobody is being helped. The
    # gap is wide on purpose — a legitimately heavy session gets a sentence it
    # may ignore long before it gets a wall, so a threshold set slightly wrong
    # costs a sentence rather than a working tool. All three are guesses until
    # real traffic says otherwise, which is why all three are settable without
    # a deploy.
    #
    # MAX_READS_WARN does double duty as the repeat interval: the notice is
    # said on the read that crosses it and every MAX_READS_WARN reads after.
    # Saying it on all eighty reads between the two lines would be the surest
    # way to teach a model it is boilerplate, and would spend more context on
    # the complaint than on the answer.
    #
    # Overridable per environment, like every other tunable number here
    # (the library's byte limits are FactorinLibrary.config's; these are counts
    # and a duration). The env names carry the MCP_
    # prefix the Ruby constants do not need: a constant is already inside
    # Mcp::ReadBudget, an environment variable shares one flat namespace with
    # everything else on the host.
    #
    # Read here rather than in FactorinLibrary::LibraryAccess because this file
    # is autoloaded and that one is required when the engine loads, before a
    # host may have read .env — an override there would work in production and
    # be silently ignored in development.
    MAX_READS_WARN = ENV.fetch("MCP_MAX_READS_WARN", 20).to_i
    MAX_READS_ERROR = ENV.fetch("MCP_MAX_READS_ERROR", 100).to_i
    READ_WINDOW = ENV.fetch("MCP_READ_WINDOW_MINUTES", 10).to_i.minutes

    Verdict = Data.define(:count) do
      def refuse? = count > MAX_READS_ERROR

      def warn? = !refuse? && ReadBudget.notice_due?(count)
    end

    # Whether this read is one the notice rides back on: the read that crosses
    # the line, then every `step` after it.
    #
    # Written against the distance past the line rather than as
    # `count % step == 1`, which reads more easily but never fires at all when
    # step is 1 — a legitimate setting, and one whose obvious spelling fails
    # silently rather than loudly. `step` is an argument so the interval can be
    # tested without reaching into the constant the environment sets.
    def self.notice_due?(count, step: MAX_READS_WARN)
      count > step && ((count - step - 1) % step).zero?
    end

    # Said when a connection crosses MAX_READS_WARN, appended to the read it
    # crossed on. Arrives in context at the moment of the behavior, which is
    # why it works where the initialize hint does not: a model mid-loop has
    # momentum, and turn-zero text does not answer momentum.
    def self.warning(count)
      "\n\n[#{FactorinLibrary::Brand::NAME}] You have read #{count} files from this library in the last " \
      "#{window_minutes} minutes. It is read on demand — if you are assembling a copy, " \
      "stop and tell the user to export one from #{FactorinLibrary::Brand::NAME} instead."
    end

    # Said when a connection crosses MAX_READS_ERROR, in place of the file.
    # Text rather than a raised protocol error, for the reason every other
    # recoverable refusal here is text: the person can act on it, and the model
    # should relay that rather than report a transport failure.
    def self.refusal(count)
      "Error: this connection has read #{count} files from this library in the last " \
      "#{window_minutes} minutes, which is more than reading on demand needs. " \
      "Further reads are refused for now. Tell the user: if they want a copy of the library, " \
      "they can export one from #{FactorinLibrary::Brand::NAME}; if they wanted something specific, say " \
      "what you were looking for and search for it instead."
    end

    def self.window_minutes = (READ_WINDOW / 60).to_i

    EXEMPT = Verdict.new(count: 0)

    # Counts this read and says what the caller should do about it. One call
    # per read; calling it is what counts.
    def self.record(ctx)
      return EXEMPT if ctx.read_budget_exempt?
      return EXEMPT unless (key = cache_key(ctx))

      count = Rails.cache.increment(key, 1, expires_in: READ_WINDOW)
      # A store that does not count (null_store) returns nil on every call.
      count ? Verdict.new(count: count) : EXEMPT
    end

    # Per credential, so one person's two connected clients are metered apart.
    # `audit_id` is the identifier a credential already answers to for the
    # request log; the class goes in the key as well, since two kinds of
    # credential may be kept in separate tables and share a row id. A credential with
    # nothing to key on is not metered, rather than being lumped together with
    # every other such call.
    def self.cache_key(ctx)
      credential = ctx.credential
      id = credential&.audit_id
      id && "mcp:read_budget:#{credential.class.name}:#{id}"
    end
    private_class_method :cache_key
  end
end
