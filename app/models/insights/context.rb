module Insights
  # Everything the rules are allowed to look at, computed once and lazily.
  # Rules never touch the database themselves.
  class Context
    DAY_WINDOWS = [
      { from: 0,  to: 6,  name: "overnight" },
      { from: 6,  to: 11, name: "in the morning" },
      { from: 11, to: 17, name: "in the afternoon" },
      { from: 17, to: 24, name: "in the evening" }
    ].freeze

    PART_HOURS = DAY_WINDOWS.map { (it[:from]...it[:to]) }.freeze

    OVERNIGHT_MINUTES = 6 * 60

    CHOPPY_CV = 40.0
    GOOD_TIR = Glucose::Aggregate::GOOD_TIR

    attr_reader :window, :dates, :low, :high, :units, :timezone

    # `readings` is optional: a caller that already loaded the window's
    # readings in this shape (the report document) hands them over instead of
    # paying for the same 26k-row scan twice.
    def initialize(window:, dates:, stats:, low:, high:, units:, timezone: Current.timezone,
                   previous: nil, previous_stats: nil, readings: nil)
      @window = window
      @dates = Array(dates)
      @stats = Array(stats)
      @low = low
      @high = high
      @units = units
      @timezone = timezone
      @previous = previous
      @previous_stats = previous_stats
      @readings = readings
    end

    def aggregate = @aggregate ||= Glucose::Aggregate.new(@stats, days: @dates.length)

    def previous_aggregate = @previous

    def day_stats = @stats

    # The previous window's `day_stats` rows, for the parts of the card that
    # compare two periods hour by hour (SPEC §8.4.1). Nil in the report, which
    # has no period before its own — every reader tolerates that.
    def previous_stats = @previous_stats

    def stats_by_day = @stats_by_day ||= @stats.index_by(&:day)

    def period_word = @window.period_word

    def format(value) = Glucose::Units.format(value, units: @units)

    def unit_label = Glucose::Units.label(@units)

    # Every reading in the window as [local minute, day, value]. One query.
    def readings
      @readings ||= begin
        return [] if @dates.empty?
        # (day, measured_at) is the covering index's own order — the same
        # ordering, since day is measured_at bucketed, but without a sort.
        GlucoseReading.where(day: @dates).order(:day, :measured_at)
                      .pluck(:measured_at, :day, :value_mgdl)
                      .map do |at, day, value|
          local = at.in_time_zone(@timezone)
          { at: at, minute: local.hour * 60 + local.min, day: day, value: value }
        end
      end
    end

    # Every reading, grouped by the day it belongs to, insertion order kept —
    # which is chronological, since `readings` is. What the sparklines draw
    # from, and what every per-day rule slices (SPEC §8.4.2).
    def readings_by_day = @readings_by_day ||= readings.group_by { it[:day] }

    # One treatments query for the whole period, every kind, and every rule
    # filters it in Ruby. This replaced the boluses-only query: the levers need
    # carbs, temp basals and adjustments too, and four queries for one period
    # would be four (SPEC §11.2).
    # Two views of one load: the rules read plain hashes, and `Charts::BasalPath`
    # needs the rows themselves. Neither is a second query.
    def treatments = @treatments ||= treatment_records.map { as_hash(it) }

    def treatment_records
      @treatment_records ||= @dates.empty? ? [] :
        Treatment.where(day: @dates).order(:day, :occurred_at).to_a
    end

    # BOLUS_KINDS, not "bolus" alone: on a looping pump SMBs are insulin too,
    # and day_stats already counts them — the rules must see the same insulin
    # story the diary shows.
    def boluses
      @boluses ||= treatments.select { Treatment::BOLUS_KINDS.include?(it[:kind]) && it[:insulin] }
                             .map { { at: it[:at], units: it[:insulin], minute: it[:minute],
                                      day: it[:day], automatic: it[:automatic] } }
    end

    # Any treatment carrying grams. Most food arrives as a meal bolus with a
    # carb count rather than as a carbs-only entry (SPEC §5.6).
    def carb_entries = @carb_entries ||= treatments.select { it[:carbs].to_f.positive? }

    # A meal is a carb entry big enough to move anything.
    def meals = @meals ||= carb_entries.select { it[:carbs] >= Thresholds::MEAL_MIN_GRAMS }

    def temp_basals = @temp_basals ||= treatments.select { it[:kind] == "temp_basal" }

    # What the person changed about the hardware (SPEC §3.5): a site change, a
    # sensor start. Off the same one load as everything else.
    def kit_events
      @kit_events ||= treatments.select { Treatment::KIT_KINDS.include?(it[:kind]) }
    end

    # What the person told the loop to do, as against what it then did
    # (SPEC §3.5).
    def adjustments
      @adjustments ||= treatments.select { Treatment::ADJUSTMENT_KINDS.include?(it[:kind]) }
    end

    # Trio sends the preset's own name in `label`, so a preset called "Sleep" is
    # not exercise and one called "Gym" is. AndroidAPS has one fixed reason.
    EXERCISE_LABEL = /\b(exercise|workout|gym|run|running|walk|walking|cycling|bike|swim|
                        sport|training|activity)\b/xi

    def exercise_adjustments
      @exercise_adjustments ||= adjustments.select do |entry|
        entry[:label].to_s.match?(EXERCISE_LABEL) ||
          (entry[:kind] == "temp_target" && entry[:label] == "Activity")
      end
    end

    # Whether this person logs carbs at all. Rules that lean on grams ask
    # first, so a lever that cannot fire for them does not have to (SPEC §4.8).
    def counts_carbs? = @counts_carbs ||= Current.user&.counts_carbs? || false

    # ---- what the loop said was on board ---------------------------------

    # Most people log carbs; some never will, and a loop gives most of its
    # insulin without a hand on it. So the rules can also ask what the loop
    # itself said was working (SPEC §5.8, §9) — and it is asked only about the
    # days a rule is already showing, never the whole period, because a busy
    # loop uploads ~551 documents a day (SPEC §11.2).
    def on_board_near(days)
      wanted = Array(days).uniq
      @on_board_near ||= {}
      @on_board_near[wanted] ||= wanted.empty? ? [] :
        OnBoardSample.where(day: wanted).order(:sampled_at).pluck(:sampled_at, :iob)
    end

    # What the loop said was working at a moment, from the nearest sample it
    # uploaded — nil past a quarter of an hour, because a loop that was not
    # reporting cannot be quoted. The caller says which days to look in, so the
    # read stays bounded.
    def iob_at(at, days:)
      window = Thresholds::IOB_MATCH_MINUTES * 60
      nearest = on_board_near(days).min_by { (it.first - at).abs }
      nearest && (nearest.first - at).abs <= window ? nearest.last : nil
    end

    # ---- what happened around a moment -----------------------------------

    # The meal's own bolus: the first real dose from an hour before the food to
    # a quarter of an hour after it. SMBs are excluded — the loop giving itself
    # insulin is not somebody deciding to pre-bolus.
    def meal_bolus(meal)
      from = meal[:at] + Thresholds::PREBOLUS_FROM_MIN.minutes
      to = meal[:at] + Thresholds::PREBOLUS_TO_MIN.minutes
      boluses.find do |bolus|
        !bolus[:automatic] && bolus[:units] >= Thresholds::BOLUS_MIN_UNITS &&
          bolus[:at] >= from && bolus[:at] <= to
      end
    end

    # Positive means dosed before eating. Nil when no bolus can be paired with
    # the food at all, which is its own answer.
    def prebolus_minutes(meal)
      bolus = meal_bolus(meal)
      bolus && ((meal[:at] - bolus[:at]) / 60).round
    end

    # The grams logged around a moment — half an hour either side, which is as
    # close as a hand-typed carb count and a dose ever get.
    def carbs_near(at)
      from = at - Thresholds::PAIR_MINUTES.minutes
      to = at + Thresholds::PAIR_MINUTES.minutes
      carb_entries.select { it[:at] >= from && it[:at] <= to }.sum { it[:carbs].to_f }
    end

    def bolus_class(bolus) = carbs_near(bolus[:at]).positive? ? "meal" : "correction"

    # Breakfast, lunch, dinner — by the clock, because that is what a person
    # means by them. Anything else is nil rather than forced into one.
    SLOTS = { breakfast: (5 * 60)...(10 * 60), lunch: (11 * 60)...(14 * 60),
              dinner: (17 * 60)...(21 * 60) }.freeze

    def slot_of(minute) = SLOTS.find { |_, hours| hours.cover?(minute) }&.first

    # How far a meal took them up: the peak in the three hours after it against
    # where they were when they started. Nil when either end is unmeasured.
    def meal_rise(meal)
      after = readings.select { it[:at] > meal[:at] && it[:at] <= meal[:at] + 3.hours }
      before = readings.select { it[:at] >= meal[:at] - 15.minutes && it[:at] <= meal[:at] }
      return nil if after.empty? || before.empty?

      after.max_by { it[:value] }[:value] - Stats.mean(before.map { it[:value] })
    end

    # Every unit the loop gave between midnight and six: the scheduled basal
    # with its temp basals laid over it, plus the boluses — SMBs included,
    # because on a looping pump they are insulin the person did not ask for.
    def overnight_insulin(day)
      basal = Charts::BasalPath.new(day, timezone: @timezone, profile: profile_for(day),
                                    temp_basals: temp_basals_touching(day)).segments
      overnight = basal.sum { overlap_units(it) }
      overnight + boluses.select { it[:day] == day && it[:minute] < OVERNIGHT_MINUTES }
                         .sum { it[:units].to_f }
    end

    # Reuses the readings already loaded rather than asking again.
    def slots
      @slots ||= Glucose::Slots.from_readings(readings)
    end

    def lows = @lows ||= readings.select { it[:value] < @low }
    def highs = @highs ||= readings.select { it[:value] > @high }

    def low_days = @low_days ||= lows.map { it[:day] }.uniq.sort

    # A low is an episode, not a reading. A run of readings under range is one
    # event, and two runs half an hour apart are the same event still going —
    # so `EPISODE_GAP_MIN` closes an episode, and crossing midnight does not
    # (SPEC §9). Every rule that counts lows counts these.
    #
    # Each episode knows where it bottomed out, when it came back up, and
    # whether it turned into a high, because that is what the rules ask.
    Episode = Struct.new(:start_at, :end_at, :nadir, :day, :part, :recovery_at,
                         :rebounded, :rebound_at, :rebound_value, keyword_init: true) do
      def minute = nadir[:minute]
      def value = nadir[:value]
    end

    def low_episodes = @low_episodes ||= build_low_episodes

    # The part of the day each low day's below-range readings mostly fell in,
    # read from `hourly` rather than from the nadir, so the previous period can
    # be compared without a second raw read (SPEC §8.4.1, §11.2). One entry per
    # low day; ties go to the earlier part.
    def low_day_parts(rows = day_stats)
      Array(rows).filter_map do |row|
        vector = DayVector.new(row)
        next unless vector.present?
        counts = PART_HOURS.map { vector.below(it) }
        next if counts.sum.zero?
        counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
      end
    end

    # `{ days:, part:, count: }` — how many low days, which part holds most of
    # them, and how many that is.
    def low_part_tally(rows = day_stats)
      parts = low_day_parts(rows)
      counts = Array.new(PART_HOURS.length, 0)
      parts.each { counts[it] += 1 }
      top = counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
      { days: parts.length, part: top, count: counts[top] }
    end

    # Share of readings above range inside each part of the day.
    def day_window_stats
      @day_window_stats ||= DAY_WINDOWS.each_with_index.map do |part, index|
        inside = readings.select { it[:minute] >= part[:from] * 60 && it[:minute] < part[:to] * 60 }
        total = inside.length
        {
          index: index,
          name: part[:name],
          from_hour: part[:from],
          to_hour: part[:to],
          from: clock_hour(part[:from]),
          to: clock_hour(part[:to]),
          above: total.zero? ? 0 : (inside.count { it[:value] > @high } * 100.0 / total).round,
          below: total.zero? ? 0 : (inside.count { it[:value] < @low } * 100.0 / total).round,
          count: total
        }
      end
    end

    # Time in range per weekday, Monday first, only where there is enough data.
    def weekday_stats
      @weekday_stats ||= (0..6).filter_map do |index|
        days = @stats.select { (it.day.wday + 6) % 7 == index && it.any_readings? }
        next nil if days.empty?
        {
          index: index,
          name: Diary::DayCell::WEEKDAYS[index],
          tir: Glucose::Aggregate.new(days, days: days.length).tir,
          days: days.length
        }
      end
    end

    def choppy_days = @choppy_days ||= @stats.select { it.cv.present? && it.cv > CHOPPY_CV }

    def clock_hour(hour)
      display = hour % 12
      display = 12 if display.zero?
      "#{display} #{hour < 12 || hour == 24 ? 'am' : 'pm'}"
    end

    private

    # One pass over the period's readings. A reading under range opens an
    # episode; the next low reading continues it while it is within
    # `EPISODE_GAP_MIN` minutes of the last one, whatever the clock says about
    # midnight.
    def build_low_episodes
      episodes = []
      open = nil

      readings.each do |reading|
        if reading[:value] < @low
          if open && (reading[:at] - open.last[:at]) / 60.0 > Thresholds::EPISODE_GAP_MIN
            episodes << close_episode(open)
            open = nil
          end
          (open ||= []) << reading
        end
      end
      episodes << close_episode(open) if open
      episodes
    end

    def close_episode(lows_in_episode)
      nadir = lows_in_episode.min_by { |reading| [ reading[:value], reading[:at] ] }
      start_at = lows_in_episode.first[:at]
      end_at = lows_in_episode.last[:at]
      rebound = first_high_after(end_at, start_at + Thresholds::REBOUND_WINDOW)

      Episode.new(
        start_at: start_at, end_at: end_at,
        nadir: { at: nadir[:at], minute: nadir[:minute], value: nadir[:value] },
        day: nadir[:day], part: part_of(nadir[:minute]),
        recovery_at: first_recovery_after(end_at),
        rebounded: rebound.present?,
        rebound_at: rebound&.dig(:at), rebound_value: rebound&.dig(:value))
    end

    def first_high_after(from, deadline)
      readings.find { it[:at] > from && it[:at] <= deadline && it[:value] > @high }
    end

    def first_recovery_after(from)
      deadline = from + Thresholds::RECOVERY_WINDOW
      readings.find { it[:at] > from && it[:at] <= deadline && it[:value] >= @low }&.dig(:at)
    end

    def part_of(minute)
      PART_HOURS.index { it.cover?(minute / 60) } || 0
    end

    # The newest profile in force on that day. One query for the period, not one
    # a day (SPEC §11.2).
    def profile_for(day)
      profiles.reverse.find { it.starts_at.to_date <= day }
    end

    def profiles
      @profiles ||= BasalProfile.where(starts_at: ..@dates.last&.end_of_day)
                                .order(:starts_at).to_a
    end

    # A temp basal that started yesterday can still be running at midnight, so
    # the day before is loaded too — from the treatments already in hand, plus
    # one small query for the day before the period's first.
    def temp_basals_touching(day)
      records = treatment_records.select do |row|
        row.kind == "temp_basal" && (row.day == day || row.day == day - 1)
      end
      day == @dates.first ? records + earlier_temp_basals : records
    end

    def earlier_temp_basals
      @earlier_temp_basals ||= @dates.empty? ? [] :
        Treatment.temp_basals.on(@dates.first - 1).chronological.to_a
    end

    # `BasalPath` hands back segments over the whole day; only the part before
    # six counts here.
    def overlap_units(segment)
      from = [ segment.start_min, 0 ].max
      to = [ segment.end_min, OVERNIGHT_MINUTES ].min
      to > from ? segment.rate * (to - from) / 60.0 : 0.0
    end

    def as_hash(row)
      { at: row.occurred_at, minute: row.minute_of_day(@timezone), day: row.day,
        kind: row.kind, insulin: row.insulin, carbs: row.carbs, rate: row.rate,
        duration_min: row.duration_min, label: row.label, automatic: row.automatic,
        target_low: row.target_low, target_high: row.target_high,
        percentage: row.percentage, indefinite: row.indefinite }
    end
  end
end
