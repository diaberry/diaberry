module Glucose
  # Readings grouped by time of day, so a whole window can be read as one
  # average day (SPEC §4.5). One indexed query, sliced in Ruby.
  #
  # 48 half-hour slots for the hour-by-hour chart; 96 quarter-hour slots for
  # the report's AGP curve.
  class Slots
    HALF_HOUR = 30
    QUARTER_HOUR = 15
    MINUTES = 1440
    DAY_SECONDS = 86_400

    PERCENTILES = [ 0, 10, 25, 50, 75, 90, 100 ].freeze

    Slot = Struct.new(:index, :from_minute, :to_minute, :count, :percentiles, keyword_init: true) do
      def p(which) = percentiles[which]
      def median = percentiles[50]
      def any? = count.positive?
    end

    attr_reader :slot_minutes, :count

    # `dates` is the exact set of days to include — already filtered by hidden
    # tags and by weekday, so the query stays a single bounded range.
    def self.for(dates, slot_minutes: HALF_HOUR, zones: Current.zones, percentiles: PERCENTILES)
      new(dates, slot_minutes: slot_minutes, zones: zones, percentiles: percentiles)
    end

    # Built from readings already in memory, so a screen that has fetched the
    # window once does not fetch it again per section.
    def self.from_readings(readings, slot_minutes: HALF_HOUR, percentiles: PERCENTILES)
      grouped = Hash.new { |hash, key| hash[key] = [] }
      readings.each { grouped[it[:minute] / slot_minutes] << it[:value] }
      new([], slot_minutes: slot_minutes, percentiles: percentiles, values_by_slot: grouped)
    end

    def initialize(dates, slot_minutes: HALF_HOUR, zones: Current.zones,
                   percentiles: PERCENTILES, values_by_slot: nil)
      @dates = Array(dates)
      @slot_minutes = slot_minutes
      @zones = Zones::Timeline.coerce(zones)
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

    # Deliberately not `pluck`: casting a stored timestamp into a Time costs
    # more than the query that fetched it. Ninety days is 26,000 rows, where
    # SQLite's own work is 8 ms and Ruby's casting is 110 — paid for a number
    # we only want an hour and a minute out of (SPEC §11.2).
    #
    # The clock is the one thing the Time was doing for us. Rows arrive in
    # (day, measured_at) order, the covering index's own — the same order,
    # because a filed date only moves forward (SPEC §4.4) — so one offset
    # carries until the clock changes, and the timeline is asked at each
    # clock change and each flight rather than 26,000 times. Exact across a
    # spring-forward, not merely close.
    def values_by_slot
      @values_by_slot ||= begin
        out = Hash.new { |hash, key| hash[key] = [] }
        return out if @dates.empty?

        offset = 0
        offset_until = -Float::INFINITY

        epochs_and_values.each do |epoch, value|
          offset, offset_until = @zones.offset_run(epoch) if epoch >= offset_until
          out[(((epoch + offset) % DAY_SECONDS) / 60) / @slot_minutes] << value
        end
        out
      end
    end

    # SQLite parses the timestamp, which is the whole point of not plucking it.
    def epochs_and_values
      epoch = Arel.sql("CAST(strftime('%s', measured_at) AS INTEGER) AS epoch")
      relation = GlucoseReading.where(day: @dates).order(:day, :measured_at)
                               .select(epoch, :value_mgdl)
      GlucoseReading.lease_connection.exec_query(relation.to_sql, "Glucose::Slots Load").rows
    end
  end
end
