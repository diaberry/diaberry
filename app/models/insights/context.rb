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

    def initialize(window:, dates:, stats:, low:, high:, units:, timezone: Current.timezone,
                   previous: nil)
      @window = window
      @dates = Array(dates)
      @stats = Array(stats)
      @low = low
      @high = high
      @units = units
      @timezone = timezone
      @previous = previous
    end

    def aggregate = @aggregate ||= Glucose::Aggregate.new(@stats, days: @dates.length)

    def previous_aggregate = @previous

    def day_stats = @stats

    def stats_by_day = @stats_by_day ||= @stats.index_by(&:day)

    def period_word = @window.period_word

    def format(value) = Glucose::Units.format(value, units: @units)

    def unit_label = Glucose::Units.label(@units)

    # Every reading in the window as [local minute, day, value]. One query.
    def readings
      @readings ||= begin
        return [] if @dates.empty?
        GlucoseReading.where(day: @dates).order(:measured_at)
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
        Treatment.where(day: @dates, kind: "bolus").where.not(insulin: nil)
                 .order(:occurred_at).pluck(:occurred_at, :insulin)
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
