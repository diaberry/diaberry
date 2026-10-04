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

    # The four event types the three AID apps use to say the user asked for
    # something different (SPEC §5.6, §8.3.5). One `eventType` per app per
    # idea, and no two of them agree on the fields.
    TEMP_TARGET_EVENT   = "Temporary Target".freeze   # Trio and AndroidAPS
    TRIO_OVERRIDE_EVENT = "Exercise".freeze           # Trio's "Adjustment"
    LOOP_OVERRIDE_EVENT = "Temporary Override".freeze # Loop's presets
    PROFILE_SWITCH_EVENT = "Profile Switch".freeze    # AndroidAPS only

    # Trio has no "indefinite" on the wire: an override with no end time is
    # uploaded as thirty days, which nobody sets by hand.
    TRIO_INDEFINITE_MINUTES = 43_200

    # A glucose target below this cannot be mg/dL — it is under the floor both
    # sensors report — so it is a mmol/L value that missed its conversion. Trio
    # compares targets in mg/dL internally but has a path that could send the
    # other unit (lib/reference/BEACON-DATA.md, "Adjustments on the wire"), and
    # the same guard costs nothing on the other two apps.
    MMOL_TARGET_CEILING = 30

    class << self
      # Entries without an `sgv` (calibrations, finger sticks) are skipped, and
      # so are ones the server has marked invalid — `isValid` is a Nocturne
      # addition that cgm-remote-monitor does not send, so only an explicit
      # false counts (lib/reference/NIGHTSCOUT-DATA.md §3).
      def reading(document, zones:)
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
          day: zones.day_of(at)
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

      # A treatment the server has been told to forget. AndroidAPS marks a
      # record invalid rather than deleting it in some paths, and a row nobody
      # should draw is better not stored at all — both doors still echo the
      # document they were handed, so the client is none the wiser.
      def treatment(document, zones:)
        return nil if document["isValid"] == false

        at = time_of(document["created_at"] || document["timestamp"] || document["date"])
        return nil if at.nil?

        # `classify` returns whatever the row's own kind needs on top of this:
        # an adjustment's label is a name rather than an eventType, and an
        # indefinite one has no duration to state.
        kind, extra = classify(document)
        {
          occurred_at: at,
          day: zones.day_of(at),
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
      # over `suggested.IOB` / `enacted.IOB`: those two disagree with each other
      # in 43% of documents because they are decisions taken at two different
      # moments, where `iob.iob` is the state
      # (lib/reference/NIGHTSCOUT-DATA.md §4). A document carrying no readable
      # IOB at all — a pump-only status, an uploader reporting its battery — is
      # not a sample of zero insulin, so it is skipped.
      def on_board_sample(document, zones:)
        at = devicestatus_time(document)
        return nil if at.nil?

        openaps = iob_block(document.dig("openaps", "iob"))
        loop_iob = document.dig("loop", "iob")
        loop_iob = {} unless loop_iob.is_a?(Hash)
        iob = float(openaps["iob"]) || float(loop_iob["iob"])
        return nil if iob.nil?

        {
          sampled_at: at,
          day: zones.day_of(at),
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
      # rather than a single object, with index 0 being now. No captured sample
      # has it (lib/reference/NIGHTSCOUT-DATA.md §10), cheap to tolerate.
      def iob_block(value)
        value = value.first if value.is_a?(Array)
        value.is_a?(Hash) ? value : {}
      end

      # Grams on board, in the order of how directly each path states it. The
      # `loop.*` shape is read from Loop's documented upload format; no captured
      # sample has it (lib/reference/NIGHTSCOUT-DATA.md §10).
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
      # the sample (lib/reference/NIGHTSCOUT-DATA.md §4).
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
          # Loop says `automatic: false` on every bolus a person gave, and an
          # uploader that says so is believed: the micro-bolus rule below is for
          # the one that says nothing (Trio,
          # lib/reference/NIGHTSCOUT-DATA.md §5), and without this line a Loop
          # user's own 2 U correction was an SMB.
          return [ "bolus", { automatic: false } ] if falsy?(document["automatic"])
          return [ "smb", { automatic: true } ] if unflagged_micro_bolus?(document, event)
          return [ "bolus", { automatic: false } ]
        end

        if event.casecmp("temp basal").zero?
          return [ "temp_basal", { automatic: automated_uploader?(document) || truthy?(smb) } ]
        end

        adjustment = adjustment_of(event, document)
        return adjustment if adjustment

        kit = kit_event_of(event)
        return kit if kit

        return [ "carbs", { automatic: false } ] if event.casecmp("carb correction").zero?
        return [ "note", { automatic: false } ] if event.casecmp("note").zero?
        return [ "bolus", { automatic: false } ] if float(document["insulin"]).to_f.positive?
        return [ "carbs", { automatic: false } ] if float(document["carbs"]).to_f.positive?

        [ "other", { automatic: false } ]
      end

      # What the person changed about the hardware (SPEC §5.6, §9 rules 20 and
      # 21). All three apps send Nightscout's own event names, so this is keyed
      # on `eventType` alone as the adjustments are. "Insulin Change" is
      # Nightscout's older name for a site change and means the same event;
      # "Sensor Change" and "Sensor Insert" are the same start under two more
      # names. `label` stays the eventType, so the diary shows what arrived.
      SITE_EVENTS = [ "Site Change", "Insulin Change" ].freeze
      SENSOR_EVENTS = [ "Sensor Start", "Sensor Change", "Sensor Insert" ].freeze

      def kit_event_of(event)
        return [ "site_change", { automatic: false } ] if SITE_EVENTS.any? { event.casecmp(it).zero? }
        return [ "sensor_start", { automatic: false } ] if SENSOR_EVENTS.any? { event.casecmp(it).zero? }
        nil
      end

      # The three adjustment kinds, or nil when this is not one of them
      # (SPEC §5.6, §8.3.5). Read from each app's source 2026-09-02; the
      # evidence is in lib/reference/BEACON-DATA.md, "Adjustments on the wire".
      #
      # Deliberately keyed on `eventType` alone and never on who uploaded it:
      # Trio is not reliably identifiable from `enteredBy`, an `Exercise`
      # relayed through someone else's Nightscout in Sidecar mode carries
      # whatever that server put there, and the fields are what tell the apps
      # apart anyway.
      def adjustment_of(event, document)
        case event
        when TEMP_TARGET_EVENT   then temp_target_of(document)
        when TRIO_OVERRIDE_EVENT then trio_override_of(document)
        when LOOP_OVERRIDE_EVENT then loop_override_of(document)
        when PROFILE_SWITCH_EVENT then profile_switch_of(document)
        else
          # AndroidAPS writes one `Note` per profile the pump accepted, an
          # "effective profile switch". It is not a note the user wrote and it
          # is not an adjustment either — it is the echo of one — so it is kept
          # and drawn nowhere.
          [ "other", { automatic: false } ] if event.casecmp("note").zero? &&
                                               document["originalProfileName"].present?
        end
      end

      # Trio names its target after the preset it came from in `notes`;
      # AndroidAPS puts one of its six fixed reasons in `reason`. Neither has
      # an open-ended temp target, so `indefinite` is stated as false rather
      # than left out: every adjustment row carries the flag, which is what
      # lets a caller write these columns straight onto a row (§5.6).
      def temp_target_of(document)
        low = target_mgdl(document["targetBottom"])
        high = target_mgdl(document["targetTop"])
        [ "temp_target", {
          automatic: false,
          label: document["notes"].presence || document["reason"].presence || "Temp Target",
          target_low: low || high,
          target_high: high || low,
          indefinite: false
        } ]
      end

      # Trio's "Adjustment" carries a name and a duration and nothing else — no
      # percentage, no target, even when the preset sets both. Display what the
      # wire carries.
      def trio_override_of(document)
        minutes = float(document["duration"])
        forever = minutes.nil? || minutes >= TRIO_INDEFINITE_MINUTES
        [ "override", {
          automatic: false,
          label: document["notes"].presence || "Custom Override",
          indefinite: forever,
          duration_min: forever ? nil : minutes
        } ]
      end

      # Loop's is the rich one: the preset's emoji and name, the insulin scale
      # factor and the correction range all travel.
      def loop_override_of(document)
        minutes = float(document["duration"])
        # Loop sends `duration` only on a finite override and `durationType`
        # only on an indefinite one, so either half of the pair answers.
        forever = document["durationType"].to_s == "indefinite" || minutes.nil?
        range = Array(document["correctionRange"]).map { target_mgdl(it) }
        scale = float(document["insulinNeedsScaleFactor"])
        [ "override", {
          automatic: false,
          label: document["reason"].presence || "Custom Override",
          percentage: scale && (scale * 100).round.to_f,
          target_low: range[0],
          target_high: range[1] || range[0],
          indefinite: forever,
          duration_min: forever ? nil : minutes
        } ]
      end

      # A switch that changes nothing about the profile it activates — full
      # strength, no time shift, no end — is a settings change and not an
      # adjustment, so it stays `other` and the lane never draws it.
      def profile_switch_of(document)
        minutes = float(document["duration"]).to_f
        # An absent percentage means the profile at its own strength.
        percentage = float(document["percentage"]) || 100.0
        # AndroidAPS sends the time shift in milliseconds; the `duration`
        # beside it is in minutes, which is exactly the trap it looks like.
        shift_min = float(document["timeshift"]).to_f / 60_000.0
        adjusting = minutes.positive? || percentage != 100.0 || !shift_min.zero?
        return [ "other", { automatic: false } ] unless adjusting

        [ "profile_switch", {
          automatic: false,
          label: document["profile"].presence || document["originalProfileName"].presence ||
            "Profile switch",
          percentage: percentage,
          timeshift_min: shift_min,
          indefinite: minutes.zero?,
          duration_min: minutes.zero? ? nil : minutes
        } ]
      end

      # mg/dL is canonical (SPEC §4.1), and every app claims to send it.
      def target_mgdl(value)
        number = float(value)
        return nil if number.nil?
        number < MMOL_TARGET_CEILING ? (number * Glucose::Units::MGDL_PER_MMOL).round(1) : number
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

      # Present and false, as against absent: `nil` is "the uploader did not
      # say", and only a stated no turns the micro-bolus rule off.
      def falsy?(value) = [ false, "false", 0, "0" ].include?(value)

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
