module Charts
  # The glucose chart for one day: a dot per reading, coloured by its bucket,
  # over a white target band (SPEC §8.3.1).
  class DayTrace
    HEIGHT = 220
    TOP = 8
    BOTTOM = 204

    # The scale is fixed so that days are comparable at a glance: 2.6 to 18
    # mmol/L, which is what the design draws.
    V_MIN_MGDL = 2.6 * Glucose::Units::MGDL_PER_MMOL
    V_MAX_MGDL = 18.0 * Glucose::Units::MGDL_PER_MMOL

    DOT_RADIUS = 2.6

    Point = Struct.new(:x, :y, :fill, :minute, :value_mgdl, keyword_init: true)

    attr_reader :low, :high, :units

    def initialize(readings, low:, high:, units:, timezone: Current.timezone)
      @readings = readings
      @low = low
      @high = high
      @units = units
      @timezone = timezone
    end

    def points
      @points ||= minute_values.map do |minute, value|
        Point.new(
          x: DayGeometry.x(minute),
          y: y(value),
          fill: Glucose::Buckets.fill(Glucose::Buckets.classify(value, low: @low, high: @high)),
          minute: minute,
          value_mgdl: value
        )
      end
    end

    def any? = @readings.any?

    # The white band between the bottom and top of the target range.
    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    # Dashed guides at the range edges and at the very-high threshold.
    def guide_lines
      [ @low, @high, Glucose::Buckets::VERY_HIGH_MGDL ].map do |value|
        { y: y(value), label: Glucose::Units.format(value, units: @units) }
      end
    end

    def legend_dots = Glucose::Buckets::KEYS.map { Glucose::Buckets.fill(it) }

    # What the scrub reads: minute and value per sample, nothing else.
    def samples = points.map { [ it.minute, it.value_mgdl ] }

    def y(value_mgdl)
      clamped = value_mgdl.clamp(V_MIN_MGDL, V_MAX_MGDL)
      (TOP + (V_MAX_MGDL - clamped) / (V_MAX_MGDL - V_MIN_MGDL) * (BOTTOM - TOP)).round(1)
    end

    private

    # Readings arrive as records (the daily view) or as the report document's
    # {minute:, value:} hashes, whose minute is already localized — reuse it
    # rather than paying for thousands of zone conversions per report.
    def minute_values
      @readings.map do |reading|
        if reading.is_a?(Hash)
          [ reading[:minute], reading[:value] ]
        else
          local = reading.measured_at.in_time_zone(@timezone)
          [ local.hour * 60 + local.min, reading.value_mgdl ]
        end
      end
    end
  end
end
