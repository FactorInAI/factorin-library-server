# frozen_string_literal: true

module FactorinLibrary
  module Storage
    # The signed URLs a disk hands out in place of a bucket's presigned ones,
    # so a file too large for a tool call goes up or comes down by HTTP on
    # every store. The host serves them (StorageTransfersController) under
    # FactorinLibrary.config.disk_transfer_url, and a disk mints none where that is
    # unset.
    #
    # A URL is the base and one token, signed with the host's secret and
    # expiring, which names one key and one direction: an upload token cannot
    # be read with, a download token cannot be written with, and neither
    # reaches any key but its own. Like a presigned URL, it is the whole
    # credential, so whoever holds it may use it until it expires.
    module Transfer
      PURPOSES = %i[upload download].freeze

      # Where the host serves transfers, without a trailing slash, or nil.
      def self.base_url = FactorinLibrary.config.disk_transfer_url.presence&.to_s&.chomp("/")

      def self.enabled? = !base_url.nil?

      # The URL for `purpose` on `key`, or nil where the host serves none.
      # `claims` ride in the token beside the key (a download's disposition).
      def self.url_for(purpose, key:, expires_in:, **claims)
        base = base_url or return nil
        "#{base}/#{token(purpose, key: key, expires_in: expires_in, **claims)}"
      end

      def self.token(purpose, key:, expires_in:, **claims)
        raise ArgumentError, "#{purpose.inspect} is not a transfer" unless PURPOSES.include?(purpose)

        verifier.generate({"key" => key, **claims.compact.stringify_keys}, expires_in: expires_in, purpose: purpose)
      end

      # What a token for `purpose` says, or nil when it is not one: forged,
      # expired, malformed or minted for the other direction.
      def self.read(purpose, token)
        claims = verifier.verified(token.to_s, purpose: purpose)
        claims if claims.is_a?(Hash) && claims["key"].is_a?(String)
      rescue ArgumentError, ActiveSupport::MessageVerifier::InvalidSignature
        nil
      end

      def self.verifier
        ActiveSupport::MessageVerifier.new(
          Rails.application.key_generator.generate_key("factorin_library/storage/transfer"),
          digest: "SHA256", serializer: JSON, url_safe: true
        )
      end
      private_class_method :verifier
    end
  end
end
