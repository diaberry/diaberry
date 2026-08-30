module Beacon
  module Serializers
    # One treatment, as `/api/v1/treatments` serves it.
    #
    # The client's own document comes back **verbatim**, because a treatment
    # carries fields Diaberry has no column for - notes, a bolus calculator's
    # working, an override's target - and dropping them would make a round trip
    # through us lossy in a way a round trip through Nightscout is not. Only
    # the fields Nightscout normalises are written over the top.
    module Treatments
      class << self
        def document(treatment)
          out = (treatment.raw.presence || fallback(treatment)).dup

          out["_id"] = treatment.source_uid
          out["created_at"] = Serializers.iso(treatment.occurred_at)
          # Nightscout drops a zero on write and serves the key as null when it
          # is absent, so a client can always read `doc.carbs` without checking.
          out["carbs"] = treatment.carbs
          out["insulin"] = treatment.insulin
          out["utcOffset"] = 0 unless out.key?("utcOffset")
          out
        end

        def collection(treatments) = treatments.map { document(it) }

        private

        # A row imported before `raw` was kept, or written by a test.
        def fallback(treatment)
          { "eventType" => treatment.label.presence || treatment.kind.to_s.humanize }
        end
      end
    end
  end
end
