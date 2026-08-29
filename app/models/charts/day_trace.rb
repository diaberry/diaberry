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

    # Both Dexcom and Libre stop reporting a number here and say HIGH instead,
    # so a chart that drew 24.0 mmol/L would be inventing precision the sensor
    # never claimed (SPEC §8.3).
    SENSOR_CEILING_MGDL = 400

    # Under this the pill is just the value: a reading a few minutes old is
    # what "now" means with a five-minute sensor.
    AGE_SHOWN_FROM = 6
    # And past this the age is the more important half, so it leads and the
    # value greys.
    AGE_LEADS_FROM = 15

    Point = Struct.new(:x, :y, :fill, :minute, :value_mgdl, keyword_init: true)

    # The readout that sits against the now-marker on today.
    NowPill = Struct.new(:value, :qualifier, :fill, :age_leads, keyword_init: true)

    attr_reader :low, :high, :units

    def initialize(readings, low:, high:, units:, timezone: Current.timezone, marker: nil)
      @readings = readings
      @low = low
      @high = high
      @units = units
      @timezone = timezone
      @marker = marker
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

    def last_point = points.last

    # How long since the newest reading, in whole minutes. Nil on a day that is
    # over: "12 minutes ago" is not a thing to say about last Tuesday.
    def age_minutes = @marker&.minutes_since(last_measured_at)

    # Old enough that the age matters more than the number.
    def stale? = age_minutes.present? && age_minutes >= AGE_LEADS_FROM

    # The pill against the marker. Nil unless the day is today and has a
    # reading in it.
    def now_pill
      return nil if @marker.nil? || @marker.cut_minute.nil? || last_point.nil?

      value_mgdl = last_point.value_mgdl
      over_ceiling = value_mgdl >= SENSOR_CEILING_MGDL

      NowPill.new(
        value: over_ceiling ? "HIGH" : Glucose::Units.format(value_mgdl, units: @units),
        qualifier: over_ceiling ? ceiling_qualifier : age_qualifier,
        fill: stale? ? "var(--ink-400)" : last_point.fill,
        age_leads: stale?
      )
    end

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

    def ceiling_qualifier
      "above #{Glucose::Units.format(SENSOR_CEILING_MGDL, units: @units)} #{Glucose::Units.label(@units)}"
    end

    def age_qualifier
      age = age_minutes
      return nil if age.nil? || age < AGE_SHOWN_FROM
      "#{age} min ago"
    end

    def last_measured_at
      last = @readings.last
      return nil if last.nil? || last.is_a?(Hash)
      last.measured_at
    end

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
