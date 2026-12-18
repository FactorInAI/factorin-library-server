require "socket"

# Outbound access, disabled. Every TCP connection a Ruby library opens goes
# through TCPSocket or Socket.tcp, and both refuse any host but this machine.
# PostgreSQL is reached through libpq, below Ruby's sockets, on a local
# socket or loopback, so the database is untouched.
#
# FACTORIN_TEST_OUTBOUND_HOSTS names hosts a run may reach besides, comma
# separated: only the live mirror sync's CI step sets it (GitHub's API, for
# the mirror's license), and every other host is refused there too.
module NoOutbound
  class Refused < StandardError; end

  LOOPBACK = %w[localhost 127.0.0.1 ::1].freeze
  ALLOWED = ENV["FACTORIN_TEST_OUTBOUND_HOSTS"].to_s.split(",").map(&:strip).reject(&:empty?).freeze

  def self.check!(host)
    return if host.nil? || LOOPBACK.include?(host.to_s) || ALLOWED.include?(host.to_s)

    raise Refused, "outbound connection to #{host} refused: the library server runs offline"
  end

  module TCPSocketGuard
    def initialize(host, *, **)
      NoOutbound.check!(host)
      super
    end
  end

  module SocketGuard
    def tcp(host, *, **, &)
      NoOutbound.check!(host)
      super
    end
  end

  TCPSocket.prepend(TCPSocketGuard)
  Socket.singleton_class.prepend(SocketGuard)
end
