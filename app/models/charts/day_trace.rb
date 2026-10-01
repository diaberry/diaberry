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

    # The readout that sits against the now-marker on today. `tone` is the
    # range bucket the value fell in, for the phone's big number, which cannot
    # take a colour inline under the CSP and picks it up from `data-tone`.
    NowPill = Struct.new(:value, :qualifier, :fill, :age_leads, :tone, keyword_init: true)

    attr_reader :low, :high, :units

    # `day:` is the day view's `Zones::Day`: with it the dots sit at the
    # elapsed minute, across the day's real length (SPEC §8.3). Without it —
    # the report's pages — they sit at the clock minute on a 24-hour axis.
    def initialize(readings, low:, high:, units:, zones: Current.zones, marker: nil, day: nil)
      @readings = readings
      @low = low
      @high = high
      @units = units
      @zones = Zones::Timeline.coerce(zones)
      @marker = marker
      @day = day
      @length = day&.length || DayGeometry::MINUTES
    end

    def points
      @points ||= minute_values.filter_map do |minute, value|
        next nil unless value.between?(V_MIN_MGDL, V_MAX_MGDL)

        Point.new(
          x: DayGeometry.x(minute, @length),
          y: y(value),
          fill: fill_for(value),
          minute: minute,
          value_mgdl: value
        )
      end
    end

    # A reading off the top or the bottom of the scale. Drawn as a caret at the
    # edge rather than a dot pinned to it: a pinned dot says 18.0 when the
    # sensor said 24, and three of them in a row would read as a plateau the
    # day never had (SPEC §8.3.1).
    def carets
      @carets ||= minute_values.filter_map do |minute, value|
        next nil if value.between?(V_MIN_MGDL, V_MAX_MGDL)

        { x: DayGeometry.x(minute, @length), edge: value > V_MAX_MGDL ? :top : :bottom,
          fill: fill_for(value) }
      end
    end

    # A label at the very top of the scale, and only on a day something went
    # past it — on an ordinary day the axis is the three guides it always was.
    def axis_top_label
      return nil if carets.none? { it[:edge] == :top }
      "#{Glucose::Units.format(V_MAX_MGDL, units: @units).sub(/\.0\z/, "")}+"
    end

    def any? = @readings.any?

    def fill_for(value_mgdl)
      Glucose::Buckets.fill(Glucose::Buckets.classify(value_mgdl, low: @low, high: @high))
    end

    def last_point = points.last

    # How long since the newest reading, in whole minutes. Nil on a day that is
    # over: "12 minutes ago" is not a thing to say about last Tuesday.
    def age_minutes = @marker&.minutes_since(last_measured_at)

    # Old enough that the age matters more than the number.
    def stale? = age_minutes.present? && age_minutes >= AGE_LEADS_FROM

    # The pill against the marker. Nil unless the day is today and has a
    # reading in it.
    def now_pill
      return nil if @marker.nil? || @marker.cut_minute.nil?

      value_mgdl = newest_value_mgdl
      return nil if value_mgdl.nil?

      over_ceiling = value_mgdl >= SENSOR_CEILING_MGDL

      NowPill.new(
        value: over_ceiling ? "HIGH" : Glucose::Units.format(value_mgdl, units: @units),
        qualifier: over_ceiling ? ceiling_qualifier : age_qualifier,
        fill: stale? ? "var(--ink-400)" : fill_for(value_mgdl),
        age_leads: stale?,
        tone: stale? ? nil : Glucose::Buckets.classify(value_mgdl, low: @low, high: @high)
      )
    end

    # The white band between the bottom and top of the target range: one
    # rectangle, the person's own range, drawn the way every other chart in the
    # app draws it. It followed a temp target's ceiling for a while (SPEC
    # §8.3.5); the step and the dashed edge that put in the middle of the plot
    # were worse to read than the thing they were correcting for.
    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    # Dashed guides at the range edges and at the very-high threshold.
    def guide_lines
      guide_values.map do |value|
        { y: y(value), label: Glucose::Units.format(value, units: @units) }
      end
    end

    # Where the guides sit, for a drawing that places them on its own scale
    # (the phone's, SPEC §8.3.7).
    def guide_values = [ @low, @high, Glucose::Buckets::VERY_HIGH_MGDL ]

    def legend_dots = Glucose::Buckets::KEYS.map { Glucose::Buckets.fill(it) }

    # What the scrub reads: minute and value per sample, nothing else.
    def samples = points.map { [ it.minute, it.value_mgdl ] }

    # Every reading, off the scale or not. The desktop scrub reads `samples`,
    # which leaves out a reading drawn as a caret; the phone's big number has
    # to say what the sensor said, 24.0 included.
    def all_samples = minute_values

    def y(value_mgdl)
      clamped = value_mgdl.clamp(V_MIN_MGDL, V_MAX_MGDL)
      (TOP + (V_MAX_MGDL - clamped) / (V_MAX_MGDL - V_MIN_MGDL) * (BOTTOM - TOP)).round(1)
    end

    private

    # The newest reading there was, whether or not it fell inside the scale:
    # a sensor that has gone off the top is exactly the case the pill exists to
    # report.
    def newest_value_mgdl
      last = @readings.last
      return nil if last.nil?
      last.is_a?(Hash) ? last[:value] : last.value_mgdl
    end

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
      @minute_values ||= @readings.map do |reading|
        if reading.is_a?(Hash)
          [ reading[:minute], reading[:value] ]
        elsif @day
          [ @day.elapsed(reading.measured_at), reading.value_mgdl ]
        else
          [ @zones.clock_minute(reading.measured_at), reading.value_mgdl ]
        end
      end
    end
  end
end
