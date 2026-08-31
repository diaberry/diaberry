module Nightscout
  # Nightscout documents in, Diaberry rows out (SPEC §5.6). Everything the UI
  # does not understand is still kept in `raw`, so a later version can read it.
  module Mapper
    BOLUS_EVENTS = [
      "Meal Bolus", "Bolus", "Correction Bolus", "Snack Bolus", "Combo Bolus"
    ].freeze

    AUTOMATED_UPLOADERS = /openaps|loop|aaps|androidaps|trio/i

    # Correction-shaped boluses: what an AID system calls its own micro-doses.
    CORRECTION_EVENTS = [ "Correction Bolus", "Bolus", "SMB" ].freeze

    # Closed loops cap their own micro-boluses at a couple of units. Anything
    # bigger is a person deciding to eat, even if it came through the loop.
    MAX_AUTOMATED_BOLUS_UNITS = 3.0

    class << self
      # Entries without an `sgv` (calibrations, finger sticks) are skipped, and
      # so are ones the server has marked invalid — `isValid` is a Nocturne
      # addition that cgm-remote-monitor does not send, so only an explicit
      # false counts (NIGHTSCOUT-DATA.md §3).
      def reading(document, timezone:)
        return nil if document["isValid"] == false

        sgv = document["sgv"]
        return nil if sgv.blank?
        at = time_of(document["date"] || document["dateString"])
        return nil if at.nil?

        {
          measured_at: at,
          value_mgdl: sgv.to_i,
          trend: document["direction"].presence,
          device: document["device"].presence,
          # The second the CGM measured, and never Nightscout's own `_id`: the
          # same reading arrives with a different `_id` on each path, and a CGM
          # does not emit two readings in one second (SPEC §5.6).
          source_uid: "sgv-#{at.to_i}",
          day: at.in_time_zone(timezone).to_date
        }
      end

      # Nightscout's own rule (`normalizeTreatmentId`): an `_id` that is not a
      # 24-character hex ObjectId was minted by the client, so it belongs in
      # `identifier` and the `_id` slot is left for the server. Public because
      # the write door runs it before mapping and before echoing, so the `_id`
      # a client gets back is the key we filed it under (SPEC §5.6).
      def normalize_client_id!(document)
        value = document["_id"]
        return document if value.blank? || object_id?(value)

        document["identifier"] = value if document["identifier"].blank?
        document.delete("_id")
        document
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
          source_uid: treatment_uid(document, at, kind),
          raw: document
        }.merge(extra.except(:automatic))
      end

      # What makes a treatment one row however it arrived (SPEC §5.6):
      # the client's own identifier first, then Loop's syncIdentifier - which
      # survives a carb edit that moves created_at - and only then the time and
      # the event type, which is what Nightscout falls back to.
      def treatment_uid(document, at, kind)
        identifier_of(document) ||
          document["syncIdentifier"].presence ||
          "tr-#{(at.to_f * 1000).round}-#{event_slug(document, kind)}"
      end

      def identifier_of(document)
        document["identifier"].presence ||
          (object_id?(document["_id"]) ? nil : document["_id"].presence)
      end

      def object_id?(value) = value.to_s.match?(/\A[a-f\d]{24}\z/i)

      def event_slug(document, kind)
        document["eventType"].to_s.parameterize.presence || kind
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

      # One devicestatus document → one on_board_samples row (SPEC §5.8).
      #
      # `openaps.iob.iob` is the net figure, and it is deliberately preferred
      # over `suggested.IOB` / `enacted.IOB`: those two disagree with each
      # other in 43% of documents because they are decisions taken at two
      # different moments, where `iob.iob` is the state
      # (NIGHTSCOUT-DATA.md §4). A document carrying no readable IOB at all —
      # a pump-only status, an uploader reporting its battery — is not a
      # sample of zero insulin, so it is skipped.
      def on_board_sample(document, timezone:)
        at = devicestatus_time(document)
        return nil if at.nil?

        openaps = iob_block(document.dig("openaps", "iob"))
        loop_iob = document.dig("loop", "iob")
        loop_iob = {} unless loop_iob.is_a?(Hash)
        iob = float(openaps["iob"]) || float(loop_iob["iob"])
        return nil if iob.nil?

        {
          sampled_at: at,
          day: at.in_time_zone(timezone).to_date,
          iob: iob,
          # Loop's `IOBStatus` sends `iob` and `basaliob` and no `bolusiob`
          # (NightscoutKit `Models/IOBStatus.swift`). Take the half it sends;
          # the other half stays nil rather than being worked out from the
          # difference, because these are the loop's numbers and not ours
          # (SPEC §5.8).
          basal_iob: float(openaps["basaliob"]) || float(loop_iob["basaliob"]),
          bolus_iob: float(openaps["bolusiob"]),
          cob: cob_of(document),
          device: document["device"].presence,
          source_uid: uid_of(document, at)
        }
      end

      def devicestatus_time(document)
        time_of(document["created_at"] || document["mills"] || document["date"])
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

      # Some OpenAPS rigs upload `openaps.iob` as an array of forecast points
      # rather than a single object, with index 0 being now. Unverified against
      # a live instance (NIGHTSCOUT-DATA.md §10), cheap to tolerate.
      def iob_block(value)
        value = value.first if value.is_a?(Array)
        value.is_a?(Hash) ? value : {}
      end

      # Grams on board, in the order of how directly each path states it. The
      # `loop.*` shape is read from Loop's documented upload format and has
      # never been probed (NIGHTSCOUT-DATA.md §10).
      def cob_of(document)
        openaps = document["openaps"]
        loop_cob = document.dig("loop", "cob")
        candidates = [
          openaps.is_a?(Hash) ? openaps.dig("suggested", "COB") : nil,
          openaps.is_a?(Hash) ? openaps.dig("enacted", "COB") : nil,
          openaps.is_a?(Hash) ? openaps["cob"] : nil,
          loop_cob.is_a?(Hash) ? loop_cob["cob"] : nil
        ]
        candidates.filter_map { float(it) }.first
      end

      # `_id` on cgm-remote-monitor, `identifier` on some v3-shaped documents.
      # Falling back to the timestamp is a last resort and a lossy one, since
      # the loop uploads two documents a few seconds apart and they sometimes
      # share a timestamp exactly — but a synthetic uid still beats dropping
      # the sample (NIGHTSCOUT-DATA.md §4).
      def uid_of(document, at)
        document["_id"].presence || document["identifier"].presence ||
          "ds-#{(at.to_f * 1000).round}"
      end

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

        if BOLUS_EVENTS.include?(event)
          return [ "smb", { automatic: true } ] if truthy?(smb)
          return [ "smb", { automatic: true } ] if unflagged_micro_bolus?(document, event)
          return [ "bolus", { automatic: false } ]
        end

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

      # Not every AID system flags its own micro-boluses. Trio, for one, uploads
      # each of them as a plain "Correction Bolus" with no isSMB and no
      # automatic — 40 a day, indistinguishable from a person correcting by
      # hand unless you look at who entered it.
      #
      # A correction-shaped bolus, carrying no carbs, uploaded by a closed-loop
      # system, is that system's own doing. A meal bolus carries carbs and stays
      # manual; a person's own carb-free correction through the loop is read as
      # automated, which only changes how it is drawn and which total it joins.
      def unflagged_micro_bolus?(document, event)
        return false unless automated_uploader?(document)
        return false unless CORRECTION_EVENTS.any? { it.casecmp(event).zero? }
        return false unless float(document["carbs"]).to_f.zero?

        units = float(document["insulin"]).to_f
        units.positive? && units <= MAX_AUTOMATED_BOLUS_UNITS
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
