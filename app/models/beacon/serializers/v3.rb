module Beacon
  module Serializers
    # The same rows, in API v3's clothes (SPEC §5.15).
    #
    # v3 is not a richer API than v1 here - it is the same data with a
    # different envelope, a different name for the id, and a server-side
    # timestamp. Two of the three tested follower apps speak it and one of them
    # speaks nothing else, which is the whole reason it exists.
    module V3
      # Every v3 response is wrapped. nightguard unwraps `result` and hands the
      # inside to the same reader it uses for v1, so what is inside has to be
      # v1's document with v3's names added, not a different document.
      def self.envelope(result) = { "status" => 200, "result" => result }

      def self.version(now: Time.current)
        envelope({
          "version" => Diaberry::VERSION,
          "apiVersion" => "3.0.0",
          "srvDate" => Serializers.ms(now)
        })
      end

      # `stamped:` is the one difference between the two doors that serve this.
      # A follower reading `/b/<token>/api/v3` wants the document's own instant
      # (SPEC §5.15, unchanged); a delta sync paging `history/{from}` wants the
      # instant the **server** last touched the row, which is its `updated_at`
      # (SPEC §5.16). Same rows, same document, one extra question.
      def self.entries(readings, stamped: false) = envelope(readings.map { entry(it, stamped:) })

      def self.treatments(rows, stamped: false) = envelope(rows.map { treatment(it, stamped:) })

      def self.devicestatus(rows, stamped: false) = envelope(rows.map { device_status(it, stamped:) })

      def self.profiles(rows, stamped: false) = envelope(rows.map { profile(it, stamped:) })

      class << self
        # v1's document, plus the three names v3 adds. **`units` is deliberately
        # absent**: nightscout's own readers prefer an entry's `units` over the
        # units in `status.json`, so putting it here would show mg/dL to
        # somebody who reads mmol/L (`NightscoutService.swift`, `units(from:)`).
        def entry(reading, stamped: false)
          document = Entries.document(reading)
          identify(document, reading.source_uid, Serializers.ms(reading.measured_at),
                   stamped ? reading : nil)
        end

        def treatment(row, stamped: false)
          document = Treatments.document(row)
          at = Serializers.ms(row.occurred_at)
          identify(document, row.source_uid, at, stamped ? row : nil).merge("date" => at)
        end

        # The loop's own document, whole, the way v1 hands it over - with the
        # server-side fields added on top rather than written into it, so what
        # the AID sent is still exactly what comes back.
        def device_status(row, stamped: false)
          document = Devicestatus.document(row).dup
          identify(document, row.source_uid, Serializers.ms(row.recorded_at),
                   stamped ? row : nil)
        end

        # The profile store as it arrived, which is the shape both AIDs upload
        # and the one the v1 door already serves.
        def profile(row, stamped: false)
          document = Profile.document(row).dup
          identify(document, row.source_uid, Serializers.ms(row.starts_at), stamped ? row : nil)
        end

        private

        # v3 calls the id `identifier` and stamps every document with when the
        # server last touched it. On the read door nothing has ever been edited
        # after it arrived, so modified and created are the document's own
        # instant; a delta sync hands in the `row` and gets the row's own
        # timestamps, which is the only thing its checkpoint can be built from.
        def identify(document, source_uid, at, row = nil)
          document.merge(
            "identifier" => source_uid,
            "srvModified" => row ? Serializers.ms(row.updated_at) : at,
            "srvCreated" => row ? Serializers.ms(row.created_at) : at,
            "mills" => at
          )
        end
      end
    end
  end
end
