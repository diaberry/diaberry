module Glucose
  # Readings grouped by time of day, so a whole window can be read as one
  # average day (PLAN §4.5). One indexed query, sliced in Ruby.
  #
  # 48 half-hour slots for the hour-by-hour chart; 96 quarter-hour slots for
  # the report's AGP curve.
  class Slots
    HALF_HOUR = 30
    QUARTER_HOUR = 15
    MINUTES = 1440

    PERCENTILES = [ 0, 10, 25, 50, 75, 90, 100 ].freeze

    Slot = Struct.new(:index, :from_minute, :to_minute, :count, :percentiles, keyword_init: true) do
      def p(which) = percentiles[which]
      def median = percentiles[50]
      def any? = count.positive?
    end

    attr_reader :slot_minutes, :count

    # `dates` is the exact set of days to include — already filtered by hidden
    # tags and by weekday, so the query stays a single bounded range.
    def self.for(dates, slot_minutes: HALF_HOUR, timezone: Current.timezone, percentiles: PERCENTILES)
      new(dates, slot_minutes: slot_minutes, timezone: timezone, percentiles: percentiles)
    end

    # Built from readings already in memory, so a screen that has fetched the
    # window once does not fetch it again per section.
    def self.from_readings(readings, slot_minutes: HALF_HOUR, percentiles: PERCENTILES)
      grouped = Hash.new { |hash, key| hash[key] = [] }
      readings.each { grouped[it[:minute] / slot_minutes] << it[:value] }
      new([], slot_minutes: slot_minutes, percentiles: percentiles, values_by_slot: grouped)
    end

    def initialize(dates, slot_minutes: HALF_HOUR, timezone: Current.timezone,
                   percentiles: PERCENTILES, values_by_slot: nil)
      @dates = Array(dates)
      @slot_minutes = slot_minutes
      @timezone = timezone
      @wanted = percentiles
      @values_by_slot = values_by_slot
    end

    def slot_count = MINUTES / @slot_minutes

    def slots
      @slots ||= begin
        grouped = values_by_slot
        @count = grouped.values.sum(&:length)
        (0...slot_count).map do |index|
          values = grouped[index]
          next Slot.new(index: index, from_minute: index * @slot_minutes,
                        to_minute: (index + 1) * @slot_minutes, count: 0, percentiles: {}) if values.blank?

          sorted = values.sort
          Slot.new(
            index: index,
            from_minute: index * @slot_minutes,
            to_minute: (index + 1) * @slot_minutes,
            count: sorted.length,
            percentiles: @wanted.index_with { Stats.quantile(sorted, it / 100.0) }
          )
        end
      end
    end

    def filled = slots.select(&:any?)

    def any? = filled.any?

    # The slot a given minute falls in — how a rule asks "what is usual at 4am".
    def at_minute(minute) = slots[(minute / @slot_minutes) % slot_count]

    private

    def values_by_slot
      @values_by_slot ||= begin
        out = Hash.new { |hash, key| hash[key] = [] }
        return out if @dates.empty?

        GlucoseReading.where(day: @dates).pluck(:measured_at, :value_mgdl).each do |at, value|
          local = at.in_time_zone(@timezone)
          minute = local.hour * 60 + local.min
          out[minute / @slot_minutes] << value
        end
        out
      end
    end
  end
end
