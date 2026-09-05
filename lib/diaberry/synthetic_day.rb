
module Diaberry
  # The day-archetype generator behind the development seeds (SPEC §10.5).
  # It emits real rows — readings, boluses, SMBs, temp basals —
  # so every screen is developable and system-testable without Nightscout.
  #
  # Development and test only. The rake task refuses to run in production.
  class SyntheticDay
    KINDS = %w[steady high lows rocky tight lows high steady].freeze

    # A planted effect, for the suite that measures whether a verdict can find
    # one (SPEC §12, LOGIC §7). The ordinary generator has no room for a
    # "+15 on nights" — its nights are 95% in range — so a scenario first gives
    # the person a reason to run an experiment (a share of nights that run
    # high) and the change lowers that share.
    #
    # Its RNG is its own: `@rng` is drawn from in a fixed order and a scenario
    # must not move it, or the day underneath the plant would change with it.
    Scenario = Struct.new(:seed, :bad_hours, :bad_rise_mmol, :share_before, :share_after,
                          :change_day, keyword_init: true) do
      def bad_hours = self[:bad_hours] || (1...5)
      def bad_rise_mmol = self[:bad_rise_mmol] || 4.5
      def seed = self[:seed] || 0

      # The day's archetype and whether its night is one of the bad ones, drawn
      # together and in that order from one stream (LOGIC §7.2). Two streams,
      # or two first draws from the same one, would make a bad night and a
      # particular archetype the same coin — and the plant would be measuring
      # the archetype.
      #
      # The archetype is drawn rather than cycled: 180 days cycling five kinds
      # puts the same kinds on the same weekdays for ever.
      def day_for(day_number)
        rng = SeededRandom.new(seed * 1_000_003 + day_number)
        kinds = KINDS.uniq
        kind = kinds[(rng.next_float * kinds.length).floor]
        share = day_number < change_day ? share_before : share_after
        [ kind, rng.next_float < share ]
      end
    end

    SCENARIOS = {
      # About +15 points on nights: what a change worth finding looks like.
      "night_fix" => Scenario.new(share_before: 0.35, share_after: 0.05, change_day: 90),
      # About +7: a real change too small for a fortnight to see.
      "night_nudge" => Scenario.new(share_before: 0.35, share_after: 0.22, change_day: 90),
      # Nothing changed. Whatever this reads is the false-positive rate.
      "night_null" => Scenario.new(share_before: 0.35, share_after: 0.35, change_day: 90)
    }.freeze

    NOISE       = { "steady" => 0.34, "high" => 0.40, "lows" => 0.46, "rocky" => 0.62, "tight" => 0.22, "verylow" => 0.30 }.freeze
    BASE_SHIFT  = { "steady" => 0.0,  "high" => 2.1,  "lows" => -0.9, "rocky" => 0.5,  "tight" => -0.2, "verylow" => -2.4 }.freeze
    MEAL_GAIN   = { "steady" => 12.5, "high" => 8.6,  "lows" => 14.0, "rocky" => 7.4,  "tight" => 16.0, "verylow" => 19.0 }.freeze
    # Carbs are divided by the gain, so a smaller multiplier is a bigger rise.
    # Breakfast answers the same grams harder than the rest of the day, which
    # is the commonest thing anyone with type 1 suspects about their own
    # mornings and the one a diary cannot check (SPEC §9 rule 15).
    MEAL_GAIN_BY_SLOT = { "Breakfast" => 0.6 }.freeze

    INTERVAL_MIN = 5
    MINUTES = 1440
    # What Trio uploads instead of "no end time" (SPEC §5.6).
    TRIO_INDEFINITE_MINUTES = Nightscout::Mapper::TRIO_INDEFINITE_MINUTES

    Reading = Struct.new(:minute, :mmol)
    Dose    = Struct.new(:minute, :units, :kind, :label)
    Basal   = Struct.new(:minute, :length, :rate, :automatic)
    # What a loop would have uploaded to `devicestatus` (SPEC §5.8). A fixture
    # generator, not a model: nothing in `app/` computes insulin or carbs on
    # board, and this exists so the fourth daily chart is developable and
    # system-testable without a Nightscout to sync from.
    Sample  = Struct.new(:minute, :iob, :basal_iob, :bolus_iob, :cob)
    # When the user told the loop to behave differently, and for how long
    # (SPEC §8.3.5). `minute` is negative on a run that began the day before;
    # `duration_min` is nil when no end time was ever set. `document` is the
    # shape the app it came from actually uploads, so the seeded row and a real
    # one are the same row — the whole point of keeping `raw`.
    Adjustment = Struct.new(:minute, :duration_min, :kind, :label, :percentage,
                            :target_low, :target_high, :timeshift_min, :indefinite,
                            :document, keyword_init: true)

    attr_reader :day, :kind, :readings, :doses, :basal, :meals, :on_board,
                :adjustments, :sensor_pct, :auto_pct, :kit_events

    # How much the overnight basal creeps per day of a seeded run. Real needs
    # drift, with the seasons and with a body, and a rule that watches for it
    # (SPEC §9 rule 17) needs a run that drifts. `day_number` is the day's
    # position in the run, so a bare `SyntheticDay.new(date)` — which passes
    # none — still generates byte-for-byte what it always did.
    OVERNIGHT_TREND_PER_DAY = 0.004

    # `index` is the day's epoch-day number, so a given date always generates
    # the same day. `day_number` is its position in the run being seeded, and
    # only the overnight basal drift uses it.
    def initialize(day, index: nil, kind: nil, day_number: nil, scenario: nil)
      @day = day
      @index = index || day.to_time(:utc).to_i / 86_400
      @scenario = scenario
      @rng = SeededRandom.for_day(@index)
      # A second stream, keyed on the date alone. The day's own `@rng` is drawn
      # from in a fixed order and nothing may reach into it out of turn, but the
      # walk has to be decided before the readings are built (a low six hours
      # after it is in the curve) and chosen again when the adjustments are
      # built last. Two draws here, once, and both places read the same answer.
      extra = SeededRandom.new(@index * 7_919 + 13)
      @walk_seed = extra.next_float
      @afterglow_seed = extra.next_float
      drawn_kind, @bad_night = @scenario ? @scenario.day_for(day_number.to_i) : [ nil, false ]
      @kind = kind || drawn_kind || KINDS[@index % KINDS.size]
      @day_number = day_number
      build
    end

    def bolus_units = doses.select { it.kind == :bolus }.sum(&:units)
    def carbs_g = meals.sum { it[:carbs] }

    private

    def r = @rng.next_float

    # A site absorbs less the longer it has been in, and it degrades rather than
    # falling off a cliff. Whether that is true of any one person is exactly
    # what §9 rule 20 asks, so the seed holds an answer — a graduated one, so
    # the rule's "each day at least as good as the next" gate is decided by the
    # shape and not by which archetypes happened to land where.
    SITE_AGE_SHIFT = { 2 => 0.25, 3 => 0.7, 4 => 0.95, 5 => 1.1 }.freeze

    # Five days, not three: the archetype cycle is six long, and a three-day
    # site would put a fixed pair of archetypes in each age bucket for ever.
    # Five and six share no factor, so every bucket sees every kind.
    SITE_DAYS = 5

    # A new sensor reads low until it has settled. Whether that is true of any
    # one person's sensors is what §9 rule 21 asks, and a rule needs 1.0 mmol/L
    # of it to clear its own threshold — plan T11.9's 0.8 is under the 18 mg/dL
    # the rule fires at, so it would have seeded a pattern nothing could see.
    SENSOR_WARMUP_MMOL = 1.3
    # Eleven days, not ten: ten and the five-day site share a factor, so every
    # sensor start would land on a fresh site and the three days before it on
    # the oldest — and the rule would read the site's decline as the sensor's
    # warm-up. Eleven shares no factor with five or with the six archetypes.
    SENSOR_DAYS = 11
    SENSOR_START_MINUTE = 1200

    def build
      noise = NOISE.fetch(@kind)
      shift = BASE_SHIFT.fetch(@kind)
      shift += SITE_AGE_SHIFT.fetch(site_age, 0.0)
      gain  = MEAL_GAIN.fetch(@kind)

      @meals = build_meals
      @dips = build_dips
      dips = @dips

      @readings = []
      value = 6.1 + shift + r * 1.7
      (0...MINUTES).step(INTERVAL_MIN) do |m|
        target = 6.4 + shift + 0.7 * Math.sin(m.to_f / MINUTES * 6.2832 - 1.1)
        @meals.each do |meal|
          dt = m - meal[:minute]
          next unless dt > -15 && dt < 270
          slot_gain = gain * MEAL_GAIN_BY_SLOT.fetch(meal[:label], 1.0)
          target += (meal[:carbs] / slot_gain) * Math.exp(-(((dt - 62) / 64.0)**2))
        end
        dips.each { |dip| target -= dip[:depth] * Math.exp(-(((m - dip[:at]).to_f / dip[:width])**2)) }
        target -= SENSOR_WARMUP_MMOL if warming_up?(m)
        target += @scenario.bad_rise_mmol if @bad_night && @scenario.bad_hours.cover?(m / 60)
        value += (target - value) * 0.13 + (r - 0.5) * noise
        value = value.clamp(2.35, 19.4)
        @readings << Reading.new(m, value)
      end

      @doses = build_doses
      @basal = build_basal
      @sensor_pct = (@kind == "rocky" ? 78 + r * 12 : 94 + r * 6).round(1)
      @auto_pct =
        case @kind
        when "rocky"   then (54 + r * 20).round
        when "verylow" then (68 + r * 14).round
        when "tight"   then (92 + r * 8).round
        else (82 + r * 16).round
        end
      thin_readings!
      mark_automated_basal!
      @on_board = build_on_board
      # Last, and it has to stay last: every `r` call moves the stream on, so
      # anything drawing from it before this point would change the readings a
      # date has always generated.
      @adjustments = build_adjustments
      @kit_events = build_kit_events
    end

    # What the person changed about the hardware (SPEC §3.5, §9 rules 20 and
    # 21). A pump site every third day and a sensor every tenth is roughly what
    # the boxes say, and the rules that read them need both to happen often
    # enough in a period to count. Keyed off the date's own number, so no draw
    # from `@rng` moves.
    KitEvent = Struct.new(:minute, :kind, :label, :document)

    # How many days a day is into its site, one to five.
    def site_age = (@index % SITE_DAYS) + 1

    def sensor_start_day? = (@index % SENSOR_DAYS).zero?
    def after_sensor_start? = ((@index - 1) % SENSOR_DAYS).zero?

    # The twelve hours from a sensor start at eight in the evening: the tail of
    # that day, and the first eight hours of the next.
    def warming_up?(minute)
      return minute >= SENSOR_START_MINUTE if sensor_start_day?
      after_sensor_start? && minute < (SENSOR_START_MINUTE + 720) - MINUTES
    end

    def build_kit_events
      out = []
      out << kit_event(480, "site_change", "Site Change") if site_age == 1
      out << kit_event(SENSOR_START_MINUTE, "sensor_start", "Sensor Start") if sensor_start_day?
      out
    end

    def kit_event(minute, kind, event)
      KitEvent.new(minute, kind, event,
                   { "eventType" => event, "enteredBy" => "Trio", "synthetic" => true })
    end

    # The adjustments lane's material (SPEC §8.3.5, §10.5). Shaped so the lane
    # and its hover card have every case they have to draw, and shaped **per
    # app**, because the three of them put wildly different amounts on the wire
    # and the card is only as rich as the document behind it:
    #
    # - a Trio `Exercise`, which carries a name and a duration and nothing
    #   else, so the thinnest card is the ordinary one;
    # - a Loop `Temporary Override` with a scale factor and a correction range,
    #   so the three-row card is developable;
    # - an AndroidAPS `Profile Switch` with a percentage and a time shift, the
    #   only app with that idea;
    # - one run **in from the day before** and one with **no end time**, the
    #   two cases the geometry has to clip.
    #
    # Some days get none, deliberately: the empty state — no lane at all, hour
    # labels tucked up — is a case too, and the design ships it on today.
    def build_adjustments
      out = []
      out << charging_override if @kind == "high" || @kind == "rocky"
      out << low_treatment_target if @kind == "lows" || @kind == "verylow"
      out << walk_target if walk_day?
      out << sleep_override if (@index % 5).zero?
      out << cruise_override if r > 0.85
      out << weekend_profile_switch if (@index % 7) == 3
      out.sort_by(&:minute)
    end

    # Loop-shaped: the rich one. A preset that leans on insulin and moves the
    # target while a phone is charging on the desk.
    def charging_override
      start = 660 + (r * 4).floor * 30
      Adjustment.new(
        minute: start, duration_min: 240.0, kind: "override", label: "🔌 Charging",
        percentage: 130.0, target_low: 90.0, target_high: 108.0, indefinite: false,
        document: { "eventType" => "Temporary Override", "reason" => "🔌 Charging",
                    "duration" => 240, "insulinNeedsScaleFactor" => 1.3,
                    "correctionRange" => [ 90, 108 ], "enteredBy" => "Loop" }
      )
    end

    # A target set by hand on the way into a low, which is the commonest reason
    # anyone touches one.
    def low_treatment_target
      start = @dips.any? ? [ 0, @dips.first[:at] - 20 ].max : 240
      target_target(start, 60, "Low treatment", 100.0)
    end

    # Late afternoon, and on a bit over half the days.
    def walk_day? = @walk_seed > 0.45

    def walk_minute = 1020 + (@walk_seed * 6).floor * 10

    def walk_target
      target_target(walk_minute, 60, "Walk", 144.0)
    end

    # The low that arrives five to seven hours after a walk rather than during
    # it, on half the days that hold one (SPEC §9 rule 18). Drawn from the
    # date's own stream so it can be known here, before the readings are built,
    # and again when the adjustments are.
    def afterglow_dip
      return nil unless walk_day? && @afterglow_seed > 0.5
      { at: walk_minute + 300 + (@afterglow_seed * 90).floor, depth: 3.4, width: 55 }
    end

    # Trio-shaped, and the one that runs in from yesterday: 22:30 the evening
    # before to 06:00 this morning.
    def sleep_override
      trio_override(-90, 450.0, "Sleep")
    end

    # Trio-shaped and open-ended. Trio has no "indefinite" on the wire — it
    # uploads thirty days — so that is what the document says and the row is
    # what the mapper makes of it.
    def cruise_override
      Adjustment.new(
        minute: 1260, duration_min: nil, kind: "override", label: "Cruise",
        indefinite: true,
        document: { "eventType" => "Exercise", "notes" => "Cruise",
                    "duration" => TRIO_INDEFINITE_MINUTES, "enteredBy" => "Trio" }
      )
    end

    # AndroidAPS-shaped: the only app that can shift the whole schedule in
    # time, and the only source of a `profile_switch` row.
    def weekend_profile_switch
      Adjustment.new(
        minute: 480, duration_min: 180.0, kind: "profile_switch",
        label: "Weekend(120%,1h)", percentage: 120.0, timeshift_min: 60.0,
        indefinite: false,
        document: { "eventType" => "Profile Switch", "profile" => "Weekend(120%,1h)",
                    "originalProfileName" => "Weekend", "percentage" => 120,
                    "timeshift" => 3_600_000, "duration" => 180, "app" => "AAPS" }
      )
    end

    def target_target(start, minutes, name, mgdl)
      Adjustment.new(
        minute: start, duration_min: minutes.to_f, kind: "temp_target", label: name,
        target_low: mgdl, target_high: mgdl, indefinite: false,
        document: { "eventType" => "Temporary Target", "notes" => name,
                    "duration" => minutes, "targetTop" => mgdl.round,
                    "targetBottom" => mgdl.round, "enteredBy" => "Trio" }
      )
    end

    def trio_override(start, minutes, name)
      Adjustment.new(
        minute: start, duration_min: minutes, kind: "override", label: name,
        indefinite: false,
        document: { "eventType" => "Exercise", "notes" => name,
                    "duration" => minutes.round, "enteredBy" => "Trio" }
      )
    end

    # A loop's own IOB/COB, at its own five-minute cadence. Shaped so the lane
    # has every case it has to draw:
    #
    # - decaying bumps after each dose, which is the ordinary picture;
    # - a **negative** stretch where the loop zero-temps, since the net figure
    #   goes below zero about a quarter of a real day (NIGHTSCOUT-DATA.md §4)
    #   and no local arithmetic could ever produce it;
    # - one twenty-minute silence on a "rocky" day, so the gap rendering is
    #   exercised rather than assumed.
    def build_on_board
      zero_temp_from = 120 + (r * 240).floor
      zero_temp_to = zero_temp_from + 90 + (r * 90).floor
      # On the grid, so the silence is a whole number of missed reports.
      silence_from = @kind == "rocky" ? 600 + (r * 80).floor * INTERVAL_MIN : nil

      (0...MINUTES).step(INTERVAL_MIN).filter_map do |m|
        next if silence_from && m >= silence_from && m < silence_from + 20

        bolus = @doses.sum { |dose| dose.units * decay(m - dose.minute, 240) }
        cob = @meals.sum { |meal| meal[:carbs] * decay(m - meal[:minute], 180) }
        # The temp-basal component: negative while the loop holds delivery
        # back, mildly positive while it runs above the schedule.
        basal = if m >= zero_temp_from && m < zero_temp_to
          -(0.35 + (zero_temp_to - m) / 240.0)
        else
          0.12 * Math.sin(m.to_f / 180.0) - 0.04
        end
        basal += (r - 0.5) * 0.06

        Sample.new(m, (basal + bolus).round(3), basal.round(3),
                   bolus.round(3), cob.round(2))
      end
    end

    # Enough of a curve to look like insulin clearing; the real numbers come
    # from the loop, and this is a seed.
    def decay(elapsed, window)
      return 0.0 unless elapsed.between?(0, window)
      (1.0 - elapsed.to_f / window)**1.3
    end

    def build_meals
      meals = [
        { minute: 455,  carbs: 38 + (r * 22).round, label: "Breakfast" },
        { minute: 760,  carbs: 48 + (r * 28).round, label: "Lunch" },
        { minute: 1115, carbs: 58 + (r * 26).round, label: "Dinner" }
      ]
      meals << { minute: 1285, carbs: 14 + (r * 16).round, label: "Evening snack" } if r > 0.45
      meals
    end

    def build_dips
      dips = []
      if @kind == "lows"
        dips << { at: 220 + (r * 90).floor, depth: 1.9 + r * 1.1, width: 70 }
        dips << { at: 900 + (r * 180).floor, depth: 1.6 + r * 1.2, width: 60 } if r > 0.4
      end
      dips << { at: 1050 + (r * 200).floor, depth: 1.7 + r * 0.9, width: 55 } if @kind == "rocky" && r > 0.5
      dips << afterglow_dip if afterglow_dip
      if @kind == "verylow"
        dips << { at: 150,  depth: 1.6, width: 210 }
        dips << { at: 640,  depth: 1.4, width: 150 }
        dips << { at: 1180, depth: 1.5, width: 130 }
      end
      dips
    end

    # Lunch goes in at the table on the days that ran high or rocky, and ten
    # minutes early on the rest. Real dosing is not uniform, and a rule about
    # what those ten minutes are worth (SPEC §9 rule 16) needs both sides of
    # the comparison to exist in the seed.
    LATE_LUNCH_KINDS = %w[high rocky].freeze

    def build_doses
      out = @meals.map do |meal|
        early = LATE_LUNCH_KINDS.include?(@kind) && meal[:label] == "Lunch" ? 0 : 10
        Dose.new([ 0, meal[:minute] - early ].max, (meal[:carbs] / 10.5 * 10).round / 10.0,
                 :bolus, meal[:label])
      end
      (r * 3).floor.times do
        out << Dose.new((r * 276).floor * 5, ((0.6 + r * 1.5) * 10).round / 10.0, :bolus, "Correction")
      end
      (0...MINUTES).step(30) do |m|
        next unless r > 0.32
        # The overnight drift is what the loop gives, not only what the basal
        # schedule says: it micro-doses through the night too, and a rule that
        # sums both (SPEC §9 rule 17) would see a trend diluted to nothing if
        # only one of them moved.
        units = drifted(m, ((0.05 + r * 0.35) * 100).round / 100.0)
        out << Dose.new(m + (r * 5).floor * 5, units, :smb, "Automated")
      end
      out.sort_by(&:minute)
    end

    # A loop in front of a low does one thing above all: it stops delivering.
    # The seeded rates never reached zero, so the on-board lane's negative
    # stretch and the temp basals beside it told two different stories, and no
    # rule that asks "had the loop already cut it?" could fire on seeded data.
    # Both draws stay, in order, whatever the segment ends up carrying: `r` is
    # one stream and a skipped call would change every reading after it.
    def build_basal
      out = []
      m = 0
      while m < MINUTES
        length = [ 20 + (r * 55).floor, MINUTES - m ].min
        rate = ((0.5 + r * 1.9) * 100).round / 100.0
        out << Basal.new(m, length, cut_before_dip?(m, length) ? 0.0 : drifted(m, rate), false)
        m += length
      end
      out
    end

    NIGHT_MINUTES = 6 * 60

    # Overnight segments only, and only when the caller said where in the run
    # this day sits.
    def drifted(minute, rate)
      return rate if @day_number.nil? || minute >= NIGHT_MINUTES
      (rate * (1 + OVERNIGHT_TREND_PER_DAY * @day_number) * 100).round / 100.0
    end

    # The run-up to a dip: anything overlapping the two hours before it bottoms
    # out, which is the stretch a rule looks back over (SPEC §9).
    def cut_before_dip?(from, length)
      @dips.any? { |dip| from < dip[:at] && from + length > dip[:at] - 120 }
    end

    # Sensor wear below 100% means gaps, not a magic number: drop a contiguous
    # run of readings so `sensor_pct` falls out of the data.
    def thin_readings!
      keep = (@readings.length * @sensor_pct / 100.0).round
      return if keep >= @readings.length
      drop = @readings.length - keep
      start = (r * (@readings.length - drop)).floor
      @readings = @readings.each_with_index.reject { |_, i| i >= start && i < start + drop }.map(&:first)
    end

    # AID systems emit continuous automated temp basals; MDI days emit none.
    # Mark segments automated until the day's target coverage is reached.
    def mark_automated_basal!
      return if @kind == "steady" && @index.even? # some days are plainly manual
      target = MINUTES * @auto_pct / 100.0
      covered = 0
      @basal.each do |segment|
        break if covered >= target
        segment.automatic = true
        covered += segment.length
      end
    end
  end
end
