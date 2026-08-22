module Charts
  # The ambulatory glucose profile: one average day drawn as smooth percentile
  # bands (SPEC §4.5, §8.7.7). 96 quarter-hour slots, p5/p25/p50/p75/p95.
  class Agp
    HEIGHT = 360
    TOP = 8
    BOTTOM = 344
    V_MIN_MGDL = DayTrace::V_MIN_MGDL
    V_MAX_MGDL = DayTrace::V_MAX_MGDL

    SLOT_MINUTES = Glucose::Slots::QUARTER_HOUR
    PERCENTILES = [ 5, 25, 50, 75, 95 ].freeze

    def initialize(slots, low:, high:, units:)
      @slots = slots
      @low = low
      @high = high
      @units = units
    end

    def self.for(dates, low:, high:, units:, readings: nil)
      slots =
        if readings
          Glucose::Slots.from_readings(readings, slot_minutes: SLOT_MINUTES, percentiles: PERCENTILES)
        else
          Glucose::Slots.for(dates, slot_minutes: SLOT_MINUTES, percentiles: PERCENTILES)
        end
      new(slots, low: low, high: high, units: units)
    end

    def any? = rows.length > 1

    def outer_band = band(95, 5)
    def inner_band = band(75, 25)
    # A lone slot is a point, not a curve — nothing to draw.
    def median_line = any? ? smooth(points_for(50)) : ""

    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    def guide_lines
      [ @low, @high, Glucose::Buckets::VERY_HIGH_MGDL ].map do |value|
        { y: y(value), label: Glucose::Units.format(value, units: @units) }
      end
    end

    def explainer
      "One average day, built from every reading in the period. The middle line is the " \
        "median; the darker band holds the middle half of readings, the lighter band nine " \
        "in ten."
    end

    def y(value_mgdl)
      clamped = value_mgdl.clamp(V_MIN_MGDL, V_MAX_MGDL)
      (TOP + (V_MAX_MGDL - clamped) / (V_MAX_MGDL - V_MIN_MGDL) * (BOTTOM - TOP)).round(1)
    end

    private

    def rows
      @rows ||= @slots.filled.map do |slot|
        { x: DayGeometry.x(slot.from_minute) }.merge(slot.percentiles)
      end
    end

    def points_for(percentile) = rows.map { [ it[:x], y(it[percentile]) ] }

    # A band is its top edge, then its bottom edge walked back, closed.
    def band(top_percentile, bottom_percentile)
      return "" unless any?

      top = points_for(top_percentile)
      bottom = points_for(bottom_percentile).reverse
      "#{smooth(top)} L #{fmt(bottom.first[0])} #{fmt(bottom.first[1])} " \
        "#{smooth(bottom).delete_prefix('M')} Z"
    end

    # Cubic segments whose control points sit halfway between neighbours: a
    # curve that never overshoots the data, which matters when the data is
    # someone's glucose.
    def smooth(points)
      return "" if points.empty?

      path = "M #{fmt(points.first[0])} #{fmt(points.first[1])}"
      points.each_cons(2) do |previous, current|
        middle = fmt((previous[0] + current[0]) / 2.0)
        path += " C #{middle} #{fmt(previous[1])}, #{middle} #{fmt(current[1])}, " \
                "#{fmt(current[0])} #{fmt(current[1])}"
      end
      path
    end

    def fmt(value) = format("%.1f", value)
  end
end
