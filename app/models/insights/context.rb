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

    attr_reader :window, :dates, :low, :high, :units, :zones

    # `readings` is optional: a caller that already loaded the window's
    # readings in this shape (the report document) hands them over instead of
    # paying for the same 26k-row scan twice.
    def initialize(window:, dates:, stats:, low:, high:, units:, zones: Current.zones,
                   previous: nil, previous_stats: nil, readings: nil)
      @window = window
      @dates = Array(dates)
      @stats = Array(stats)
      @low = low
      @high = high
      @units = units
      @zones = Zones::Timeline.coerce(zones)
      @previous = previous
      @previous_stats = previous_stats
      @readings = readings
    end

    # Wear is measured over this context's own dates, so a day a tag filter
    # hides is not a day the sensor was off.
    def aggregate
      @aggregate ||= Glucose::Aggregate.new(
        @stats, days: @dates.length,
        wear: Glucose::Wear.new(@stats, dates: @dates, today: @window.today))
    end

    def previous_aggregate = @previous

    def day_stats = @stats

    # The previous window's `day_stats` rows, for the card's check that the
    # period before has enough sensor wear to compare with (SPEC §8.4.1). Nil
    # in the report, which has no period before its own — every reader
    # tolerates that.
    def previous_stats = @previous_stats

    def stats_by_day = @stats_by_day ||= @stats.index_by(&:day)

    def period_word = @window.period_word

    def format(value) = Glucose::Units.format(value, units: @units)

    def unit_label = Glucose::Units.label(@units)

    # Every reading in the window as [clock minute, day, value]. One query.
    def readings
      @readings ||= begin
        return [] if @dates.empty?
        # (day, measured_at) is the covering index's own order — the same
        # ordering, since day is measured_at bucketed, but without a sort.
        GlucoseReading.where(day: @dates).order(:day, :measured_at)
                      .pluck(:measured_at, :day, :value_mgdl)
                      .map do |at, day, value|
          { at: at, minute: @zones.clock_minute(at), day: day, value: value }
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

    # The two subsets every low rule looks back through, filtered once. A loop
    # uploads four thousand boluses and four thousand temp basals in ninety
    # days, and perhaps a twentieth of each can ever match: the doses a person
    # gave, and the stretches the loop delivered nothing. Scanning the whole
    # set per episode was the same answer for twenty times the work.
    def hand_boluses
      @hand_boluses ||= boluses.reject { it[:automatic] }
                               .select { it[:units] >= Thresholds::BOLUS_MIN_UNITS }
    end

    def zero_temp_basals = @zero_temp_basals ||= temp_basals.select { it[:rate]&.zero? }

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

    # The readings of the days a window touches, as a candidate set for a
    # caller that then applies its own bounds. `readings` is the whole period —
    # 24,000 rows at ninety days — and a rule asking "the three hours after
    # this meal" for three hundred meals walked all of them three hundred
    # times. SPEC §11.2 is about queries; this is the same idea in Ruby, and it
    # was worth a minute of wall clock on the Patterns page.
    def readings_touching(from, to)
      # The date a moment is filed under only ever moves forward (SPEC §4.4),
      # so the days between the two ends are the days to slice.
      first = @zones.day_of(from)
      last = @zones.day_of(to)
      return day_slice(first, from, to) if first == last
      (first..last).flat_map { day_slice(it, from, to) }
    end

    # A day's readings are chronological, so the window is a slice and not a
    # scan: three hours of a day is thirty-six readings out of two hundred and
    # seventy, and a caller asking three hundred times feels the difference.
    # The bounds are inclusive; a caller with a half-open window applies its
    # own predicate to the slice, which is small.
    def day_slice(day, from, to)
      rows = readings_by_day[day]
      return [] if rows.nil?

      low = rows.bsearch_index { it[:at] >= from }
      return [] if low.nil?
      high = rows.bsearch_index { it[:at] > to } || rows.length
      rows[low...high]
    end

    # Boluses of one day, for the same reason: `meal_bolus` is asked once per
    # meal and there are four thousand boluses in ninety days of a loop.
    def boluses_by_day = @boluses_by_day ||= boluses.group_by { it[:day] }

    # ---- what the loop said was on board ---------------------------------

    # Most people log carbs; some never will, and a loop gives most of its
    # insulin without a hand on it. So the rules can also ask what the loop
    # itself said was working (SPEC §5.8, §9) — and it is asked only about the
    # days a rule is already showing, never the whole period, because a busy
    # loop uploads ~551 documents a day (SPEC §11.2).
    # What the loop said was on board at each of a rule's moments, read for the
    # days those moments fall on and no others (SPEC §11.2).
    #
    # A busy loop uploads ~551 documents a day, so the period is fifty thousand
    # rows and reading all of it costs a fifth of the Patterns page. A rule
    # asking about its twenty low days pays for twenty days. Loads accumulate
    # across rules, so two rules whose days overlap share one read rather than
    # pulling the same rows twice.
    #
    # Fetching only a quarter of an hour either side of each moment was tried
    # and is worse: ninety OR'd ranges against half a million rows defeat the
    # index, and the page went from 563 ms to 881 ms.
    def iob_at_each(times)
      wanted = Array(times).uniq
      return {} if wanted.empty? || @dates.empty?

      samples = on_board_samples_for(wanted.map { @zones.day_of(it) }.uniq)
      wanted.index_with { |at| nearest_iob(samples, at.to_i) }
    end

    # What the loop usually had on board at each of these clock times: the median
    # over other days of the period, a fortnight of them at most so that a rule
    # still does not read every sample there is. Nil where too few can answer.
    def usual_iob_at(times, except:)
      midnights = spread(@dates - except, Thresholds::IOB_USUAL_DAYS).map { @zones.bounds(it).first }
      times.uniq.index_with do |at|
        minute = @zones.clock_minute(at)
        seen = iob_at_each(midnights.map { it + minute.minutes }).values.compact
        Stats.median(seen) if seen.length >= Thresholds::IOB_USUAL_MIN
      end
    end

    def spread(days, count)
      return days if days.length <= count
      Array.new(count) { days[it * days.length / count] }
    end

    # Epoch seconds, not timestamps. Casting twenty-six thousand strings into
    # `TimeWithZone` was seventy per cent of this read — 103 ms of it — and
    # nothing here needs a zone or a sub-second: the tolerance is a quarter of
    # an hour and the comparison is `<=`. Integers, and the same answer.
    SAMPLED_EPOCH = "CAST(strftime('%s', sampled_at) AS INTEGER)".freeze

    def on_board_samples_for(days)
      @on_board_loaded ||= []
      @on_board_samples ||= []
      missing = (days & @dates) - @on_board_loaded
      if missing.any?
        @on_board_loaded.concat(missing)
        fresh = OnBoardSample.where(day: missing).order(:sampled_at)
                             .pluck(Arel.sql(SAMPLED_EPOCH), :iob)
        @on_board_samples = (@on_board_samples + fresh).sort_by!(&:first)
      end
      @on_board_samples
    end

    # What the loop said was working at a moment, from the nearest sample it
    # uploaded — nil past a quarter of an hour, because a loop that was not
    # reporting cannot be quoted.
    IOB_MATCH_SECONDS = Thresholds::IOB_MATCH_MINUTES * 60

    # The rows come back ordered, so the nearest is one of the two either side
    # of the insertion point. `at` is epoch seconds, as the samples are. Nil
    # past a quarter of an hour, because a loop that was not reporting cannot
    # be quoted.
    def nearest_iob(samples, at)
      return nil if samples.empty?

      index = samples.bsearch_index { |sampled_at, _| sampled_at >= at } || samples.length
      neighbours = []
      neighbours << samples[index - 1] if index.positive?
      neighbours << samples[index] if index < samples.length
      return nil if neighbours.empty?

      nearest = neighbours.min_by { (it.first - at).abs }
      (nearest.first - at).abs <= IOB_MATCH_SECONDS ? nearest.last : nil
    end

    # ---- what happened around a moment -----------------------------------

    # The meal's own bolus: the first real dose from an hour before the food to
    # a quarter of an hour after it. SMBs are excluded — the loop giving itself
    # insulin is not somebody deciding to pre-bolus.
    def meal_bolus(meal)
      from = meal[:at] + Thresholds::PREBOLUS_FROM_MIN.minutes
      to = meal[:at] + Thresholds::PREBOLUS_TO_MIN.minutes
      # An hour before the food can be yesterday, so both days are candidates;
      # the predicate is unchanged and decides.
      candidates = [ boluses_by_day[@zones.day_of(from)],
                     boluses_by_day[meal[:day]] ].compact.reduce(:|) || []
      candidates.find do |bolus|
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

    MEAL_WINDOW = 3.hours
    MEAL_BASELINE = 15.minutes

    # The highest reading in the three hours after a meal. Computed once per
    # meal and memoised, because three rules ask for it — `meal_rise` for the
    # size of the rise, and two more for the reading itself to put a dot on.
    def meal_peak(meal)
      @meal_peak ||= {}
      at = meal[:at]
      return @meal_peak[at] if @meal_peak.key?(at)

      @meal_peak[at] = readings_touching(at, at + MEAL_WINDOW)
                         .select { it[:at] > at && it[:at] <= at + MEAL_WINDOW }
                         .max_by { it[:value] }
    end

    # How far a meal took them up: the peak in the three hours after it against
    # where they were when they started. Nil when either end is unmeasured.
    def meal_rise(meal)
      @meal_rise ||= {}
      at = meal[:at]
      return @meal_rise[at] if @meal_rise.key?(at)

      peak = meal_peak(meal)
      before = readings_touching(at - MEAL_BASELINE, at)
                 .select { it[:at] >= at - MEAL_BASELINE && it[:at] <= at }
      @meal_rise[at] = if peak.nil? || before.empty?
        nil
      else
        peak[:value] - Stats.mean(before.map { it[:value] })
      end
    end

    # Every unit the loop gave between midnight and six: the scheduled basal
    # with its temp basals laid over it, plus the boluses — SMBs included,
    # because on a looping pump they are insulin the person did not ask for.
    def overnight_insulin(day)
      @overnight_insulin ||= {}
      @overnight_insulin[day] ||= overnight_insulin_for(day)
    end

    def overnight_insulin_for(day)
      basal = Charts::BasalPath.new(day, zones: @zones, profile: profile_for(day),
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
                         :rebounded, :rebound_at, :rebound_value, :minutes, keyword_init: true) do
      def minute = nadir[:minute]
      def value = nadir[:value]
      def very_low? = value < Glucose::Buckets::VERY_LOW_MGDL

      # Long enough, or deep enough, to be a low rather than a dip.
      def lasting? = minutes >= Thresholds::LOW_MIN_MINUTES || very_low?
    end

    def low_episodes = @low_episodes ||= build_low_episodes

    # The lows a pattern is made of, without the quick dips. The card, the
    # diary and every percentage still count each reading.
    def lasting_lows = @lasting_lows ||= low_episodes.select(&:lasting?)
    def lasting_low_days = @lasting_low_days ||= lasting_lows.map(&:day).uniq.sort

    # The first low episode that began inside a window. Episodes are built in
    # order, so this is a binary search: four rules ask it in nested loops, and
    # `exercise_afterglow` asks it two thousand times to work out how often a
    # low follows a walk on a day with no walk in it.
    def low_episode_between(from, to)
      starts = episode_starts
      index = starts.bsearch_index { it >= from }
      return nil if index.nil?
      episode = low_episodes[index]
      episode if episode && episode.start_at <= to
    end

    def episode_starts = @episode_starts ||= low_episodes.map(&:start_at)

    # The part of the day each low day's below-range readings mostly fell in,
    # read from `hourly` rather than from the nadir, so the previous period can
    # be compared without a second raw read (SPEC §8.4.1, §11.2). One entry per
    # low day; ties go to the earlier part.
    def low_day_parts(rows = day_stats) = Array(rows).filter_map { low_part_of(it) }

    def low_part_of(row)
      vector = DayVector.new(row)
      return nil unless vector.present?
      counts = PART_HOURS.map { vector.below(it) }
      return nil if counts.sum.zero?
      counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
    end

    # `{ day => part }` for the days with a lasting low: the part that held most
    # of its low minutes, ties to the earlier.
    def lasting_low_parts
      @lasting_low_parts ||= lasting_lows.group_by(&:day).transform_values do |episodes|
        episodes.group_by(&:part).max_by { |part, lows| [ lows.sum(&:minutes), -part ] }.first
      end
    end

    # `{ days:, part:, count:, named: }` — how many low days, which part holds
    # most of them, how many that is, and whether that is enough to say when
    # the lows were: more than half of the low days, which is never one day in
    # two and never a tie (SPEC §8.4.1, §9). Below that there is no part to
    # name, and `part` is only where the tie-break landed. One definition of
    # "mostly" for the card's grey line, which counts every low day, and the Low
    # days row, which counts the lasting ones.
    def low_part_tally(rows = day_stats) = tally_parts(low_day_parts(rows))

    def lasting_low_tally = tally_parts(lasting_low_parts.values)

    def tally_parts(parts)
      counts = Array.new(PART_HOURS.length, 0)
      parts.each { counts[it] += 1 }
      top = counts.each_with_index.max_by { |count, index| [ count, -index ] }.last
      { days: parts.length, part: top, count: counts[top], named: counts[top] * 2 > parts.length }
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
          from: Clock.hour(part[:from]),
          to: Clock.hour(part[:to]),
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

    private

    # One pass over the period's readings. A reading under range opens an
    # episode; the next low reading continues it while it is within
    # `EPISODE_GAP_MIN` minutes of the last one, whatever the clock says about
    # midnight.
    def build_low_episodes
      episodes = []
      open = nil

      readings.each_with_index do |reading, index|
        if reading[:value] < @low
          if open && (reading[:at] - open.last[:at]) / 60.0 > Thresholds::EPISODE_GAP_MIN
            episodes << close_episode(open)
            open = nil
          end
          (open ||= []) << reading.merge(minutes: minutes_until(readings[index + 1], reading))
        end
      end
      episodes << close_episode(open) if open
      episodes
    end

    # How long one reading stands for: until the next, up to a cap, so a sensor
    # that went quiet is not an hour of low.
    def minutes_until(following, reading)
      return DayStat::DEFAULT_INTERVAL_MIN if following.nil?
      [ (following[:at] - reading[:at]) / 60.0, Thresholds::LOW_READING_CAP ].min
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
        minutes: lows_in_episode.sum { it[:minutes] }.round,
        recovery_at: first_recovery_after(end_at),
        rebounded: rebound.present?,
        rebound_at: rebound&.dig(:at), rebound_value: rebound&.dig(:value))
    end

    # Both of these are asked once per episode, and both used to walk the whole
    # period to answer a question about the next two or three hours: thirty-odd
    # episodes against twenty-five thousand readings, twice, was four hundred
    # milliseconds of the Patterns page on its own.
    def first_high_after(from, deadline)
      readings_touching(from, deadline)
        .find { it[:at] > from && it[:at] <= deadline && it[:value] > @high }
    end

    def first_recovery_after(from)
      deadline = from + Thresholds::RECOVERY_WINDOW
      readings_touching(from, deadline)
        .find { it[:at] > from && it[:at] <= deadline && it[:value] >= @low }&.dig(:at)
    end

    def part_of(minute)
      PART_HOURS.index { it.cover?(minute / 60) } || 0
    end

    # The newest profile in force on that day: the last to start before the day
    # ended, the rule `BasalProfile.active_on` uses (SPEC §4.4). One query for
    # the period, not one a day (SPEC §11.2).
    def profile_for(day)
      ending = @zones.bounds(day).last
      profiles.reverse.find { it.starts_at < ending }
    end

    def profiles
      @profiles ||= @dates.empty? ? [] : BasalProfile.where(starts_at: ...@zones.bounds(@dates.last).last)
                                                     .order(:starts_at).to_a
    end

    # A temp basal that started yesterday can still be running at midnight, so
    # the day before is loaded too — from the treatments already in hand, plus
    # one small query for the day before the period's first.
    # Indexed once: `overnight_insulin` asks for a day at a time and there are
    # nine thousand treatment records in ninety days, so scanning them per day
    # was half a million comparisons for one rule.
    def temp_basal_records_by_day
      @temp_basal_records_by_day ||=
        treatment_records.select { it.kind == "temp_basal" }.group_by(&:day)
    end

    def temp_basals_touching(day)
      records = (temp_basal_records_by_day[day] || []) +
                (temp_basal_records_by_day[day - 1] || [])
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
      { at: row.occurred_at, minute: row.minute_of_day(@zones), day: row.day,
        kind: row.kind, insulin: row.insulin, carbs: row.carbs, rate: row.rate,
        duration_min: row.duration_min, label: row.label, automatic: row.automatic,
        target_low: row.target_low, target_high: row.target_high,
        percentage: row.percentage, indefinite: row.indefinite }
    end
  end
end
