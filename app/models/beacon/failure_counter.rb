module Beacon
  # A rate limit for guesses rather than for traffic (SPEC §6.6).
  #
  # The doors are the one surface reachable without a passkey, so a wrong
  # secret and an unknown share token both cost the address that sent them.
  # Nightscout adds five seconds of delay per failure; sleeping a Puma thread
  # is worse than answering, so this refuses instead.
  #
  # Counted per address in the cache, expiring on its own, because a table of
  # failed guesses would be a table someone has to clean up.
  module FailureCounter
    ALLOWED = 10
    WINDOW = 1.minute

    class << self
      def hit!(address)
        key = key_for(address)
        # `increment` on a missing key writes nothing in some stores, so the
        # first failure seeds it and the rest count up.
        Rails.cache.increment(key, 1, expires_in: WINDOW) ||
          Rails.cache.write(key, 1, expires_in: WINDOW, raw: true)
      end

      def locked_out?(address) = Rails.cache.read(key_for(address), raw: true).to_i >= ALLOWED

      def forget(address) = Rails.cache.delete(key_for(address))

      private

      def key_for(address) = "diaberry:beacon:failures:#{address}"
    end
  end
end
