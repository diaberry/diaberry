module Nightscout
  # Nightscout documents in, Diaberry rows out (PLAN §5.6). Everything the UI
  # does not understand is still kept in `raw`, so a later version can read it.
  module Mapper
    BOLUS_EVENTS = [
      "Meal Bolus", "Bolus", "Correction Bolus", "Snack Bolus", "Combo Bolus"
    ].freeze

    AUTOMATED_UPLOADERS = /openaps|loop|aaps|androidaps|trio/i

    class << self
      # Entries without an `sgv` (calibrations, finger sticks) are skipped.
      def reading(document, timezone:)
        sgv = document["sgv"]
        return nil if sgv.blank?
        at = time_of(document["date"] || document["dateString"])
        return nil if at.nil?

        {
          measured_at: at,
          value_mgdl: sgv.to_i,
          trend: document["direction"].presence,
          source_uid: document["_id"].presence || "sgv-#{at.to_i}",
          day: at.in_time_zone(timezone).to_date
        }
      end

      def treatment(document, timezone:)
        at = time_of(document["created_at"] || document["timestamp"] || document["date"])
        return nil if at.nil?

        kind, extra = classify(document)
        {
          occurred_at: at,
          day: at.in_time_zone(timezone).to_date,
          kind: kind,
          insulin: float(document["insulin"]),
          carbs: float(document["carbs"]),
          rate: float(document["rate"] || document["absolute"]),
          duration_min: float(document["duration"]),
          automatic: extra[:automatic],
          label: document["eventType"].presence || kind.humanize,
          source_uid: document["_id"].presence || "tr-#{at.to_i}-#{kind}",
          raw: document
        }.merge(extra.except(:automatic))
      end

      # profile.json holds a list of profile documents; each carries a named
      # store with a `basal` array of { time: "00:00", value: 0.85 }.
      # The timestamps used to page a window, read straight off the document so
      # that entries Diaberry does not store still move the cursor along.
      def entry_time(document)
        time_of(document["date"] || document["dateString"])
      end

      def treatment_time(document)
        time_of(document["created_at"] || document["timestamp"] || document["date"])
      end

      def basal_profile(document)
        store = document["store"] || {}
        name = document["defaultProfile"].presence || store.keys.first
        profile = store[name] || {}
        basal = Array(profile["basal"])
        return nil if basal.empty?

        {
          starts_at: time_of(document["startDate"] || document["created_at"]) || Time.current,
          schedule: basal.filter_map { |step| basal_step(step) }.sort_by { it["minutes"] },
          source_uid: document["_id"].presence || "profile-#{name}"
        }
      end

      private

      def basal_step(step)
        minutes =
          if step["timeAsSeconds"].present?
            step["timeAsSeconds"].to_i / 60
          elsif step["time"].present?
            hours, mins = step["time"].to_s.split(":")
            hours.to_i * 60 + mins.to_i
          end
        return nil if minutes.nil?
        { "minutes" => minutes, "rate" => step["value"].to_f }
      end

      def classify(document)
        event = document["eventType"].to_s
        smb = document["isSMB"] || document["automatic"]

        return [ "smb", { automatic: true } ] if event.casecmp("smb").zero?
        return [ "smb", { automatic: true } ] if BOLUS_EVENTS.include?(event) && truthy?(smb)
        return [ "bolus", { automatic: false } ] if BOLUS_EVENTS.include?(event)

        if event.casecmp("temp basal").zero?
          return [ "temp_basal", { automatic: automated_uploader?(document) || truthy?(smb) } ]
        end

        return [ "carbs", { automatic: false } ] if event.casecmp("carb correction").zero?
        return [ "note", { automatic: false } ] if event.casecmp("note").zero?
        return [ "bolus", { automatic: false } ] if float(document["insulin"]).to_f.positive?
        return [ "carbs", { automatic: false } ] if float(document["carbs"]).to_f.positive?

        [ "other", { automatic: false } ]
      end

      def automated_uploader?(document)
        "#{document['enteredBy']} #{document['device']}".match?(AUTOMATED_UPLOADERS)
      end

      def truthy?(value) = [ true, "true", 1, "1" ].include?(value)

      def float(value)
        return nil if value.nil? || value.to_s.strip.empty?
        Float(value)
      rescue ArgumentError, TypeError
        nil
      end

      def time_of(value)
        case value
        when Numeric then Time.at(value / 1000.0).utc
        when String
          return Time.at(value.to_i / 1000.0).utc if value.match?(/\A\d{10,}\z/)
          Time.parse(value).utc
        end
      rescue ArgumentError, RangeError
        nil
      end
    end
  end
end
