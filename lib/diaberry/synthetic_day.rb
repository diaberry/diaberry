
module Diaberry
  # The day-archetype generator behind the development seeds (SPEC §10.5).
  # It emits real rows — readings, boluses, SMBs, temp basals —
  # so every screen is developable and system-testable without Nightscout.
  #
  # Development and test only. The rake task refuses to run in production.
  class SyntheticDay
    KINDS = %w[steady high lows rocky tight lows high steady].freeze

    NOISE       = { "steady" => 0.34, "high" => 0.40, "lows" => 0.46, "rocky" => 0.62, "tight" => 0.22, "verylow" => 0.30 }.freeze
    BASE_SHIFT  = { "steady" => 0.0,  "high" => 2.1,  "lows" => -0.9, "rocky" => 0.5,  "tight" => -0.2, "verylow" => -2.4 }.freeze
    MEAL_GAIN   = { "steady" => 12.5, "high" => 8.6,  "lows" => 14.0, "rocky" => 7.4,  "tight" => 16.0, "verylow" => 19.0 }.freeze

    INTERVAL_MIN = 5
    MINUTES = 1440

    Reading = Struct.new(:minute, :mmol)
    Dose    = Struct.new(:minute, :units, :kind, :label)
    Basal   = Struct.new(:minute, :length, :rate, :automatic)
    # What a loop would have uploaded to `devicestatus` (SPEC §5.8). A fixture
    # generator, not a model: nothing in `app/` computes insulin or carbs on
    # board, and this exists so the fourth daily chart is developable and
    # system-testable without a Nightscout to sync from.
    Sample  = Struct.new(:minute, :iob, :basal_iob, :bolus_iob, :cob)

    attr_reader :day, :kind, :readings, :doses, :basal, :meals, :on_board,
                :sensor_pct, :auto_pct

    # `index` is the day's epoch-day number, so a given date always generates
    # the same day.
    def initialize(day, index: nil, kind: nil)
      @day = day
      @index = index || day.to_time(:utc).to_i / 86_400
      @rng = SeededRandom.for_day(@index)
      @kind = kind || KINDS[@index % KINDS.size]
      build
    end

    def bolus_units = doses.select { it.kind == :bolus }.sum(&:units)
    def carbs_g = meals.sum { it[:carbs] }

    private

    def r = @rng.next_float

    def build
      noise = NOISE.fetch(@kind)
      shift = BASE_SHIFT.fetch(@kind)
      gain  = MEAL_GAIN.fetch(@kind)

      @meals = build_meals
      dips = build_dips

      @readings = []
      value = 6.1 + shift + r * 1.7
      (0...MINUTES).step(INTERVAL_MIN) do |m|
        target = 6.4 + shift + 0.7 * Math.sin(m.to_f / MINUTES * 6.2832 - 1.1)
        @meals.each do |meal|
          dt = m - meal[:minute]
          next unless dt > -15 && dt < 270
          target += (meal[:carbs] / gain) * Math.exp(-(((dt - 62) / 64.0)**2))
        end
        dips.each { |dip| target -= dip[:depth] * Math.exp(-(((m - dip[:at]).to_f / dip[:width])**2)) }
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
      if @kind == "verylow"
        dips << { at: 150,  depth: 1.6, width: 210 }
        dips << { at: 640,  depth: 1.4, width: 150 }
        dips << { at: 1180, depth: 1.5, width: 130 }
      end
      dips
    end

    def build_doses
      out = @meals.map do |meal|
        Dose.new([ 0, meal[:minute] - 10 ].max, (meal[:carbs] / 10.5 * 10).round / 10.0, :bolus, meal[:label])
      end
      (r * 3).floor.times do
        out << Dose.new((r * 276).floor * 5, ((0.6 + r * 1.5) * 10).round / 10.0, :bolus, "Correction")
      end
      (0...MINUTES).step(30) do |m|
        next unless r > 0.32
        out << Dose.new(m + (r * 5).floor * 5, ((0.05 + r * 0.35) * 100).round / 100.0, :smb, "Automated")
      end
      out.sort_by(&:minute)
    end

    def build_basal
      out = []
      m = 0
      while m < MINUTES
        length = [ 20 + (r * 55).floor, MINUTES - m ].min
        out << Basal.new(m, length, ((0.5 + r * 1.9) * 100).round / 100.0, false)
        m += length
      end
      out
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
