module Beacon
  module Serializers
    # One glucose reading, as `/api/v1/entries` serves it.
    #
    # `sgv` is mg/dL by definition - Nightscout's own unit for this field - so
    # nothing here goes through `Glucose::Units`. The follower's app converts
    # for its own reader, which is the whole reason the field is canonical.
    module Entries
      class << self
        def document(reading)
          at = reading.measured_at
          out = {
            "_id" => reading.source_uid,
            "type" => "sgv",
            "sgv" => reading.value_mgdl,
            "date" => Serializers.ms(at),
            "dateString" => Serializers.iso(at),
            "sysTime" => Serializers.iso(at),
            "mills" => Serializers.ms(at),
            "utcOffset" => 0
          }
          # Omitted rather than null: Nightscout leaves an absent direction out,
          # and a follower app that sees the key expects an arrow behind it.
          out["direction"] = reading.trend if reading.trend.present?
          out["device"] = reading.device if reading.device.present?
          out
        end

        def collection(readings) = readings.map { document(it) }
      end
    end
  end
end
