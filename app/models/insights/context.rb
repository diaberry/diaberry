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

    def boluses
      @boluses ||= begin
        return [] if @dates.empty?
        # BOLUS_KINDS, not "bolus" alone: on a looping pump SMBs are insulin
        # too, and day_stats already counts them — the rules must see the same
        # insulin story the diary shows.
        Treatment.where(day: @dates, kind: Treatment::BOLUS_KINDS).where.not(insulin: nil)
                 .order(:day, :occurred_at).pluck(:occurred_at, :insulin)
                 .map { |at, units| { at: at, units: units } }
      end
    end

    # Reuses the readings already loaded rather than asking again.
    def slots
      @slots ||= Glucose::Slots.from_readings(readings)
    end

    def lows = @lows ||= readings.select { it[:value] < @low }
    def highs = @highs ||= readings.select { it[:value] > @high }

    def low_days = @low_days ||= lows.map { it[:day] }.uniq.sort

    # Share of readings above range inside each part of the day.
    def day_window_stats
      @day_window_stats ||= DAY_WINDOWS.map do |part|
        inside = readings.select { it[:minute] >= part[:from] * 60 && it[:minute] < part[:to] * 60 }
        total = inside.length
        {
          name: part[:name],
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
  end
end
