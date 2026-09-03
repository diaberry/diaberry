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

    # How much clearance a moved ceiling keeps above the bottom of the range, so
    # that a low temp target narrows the band rather than closing it: 1.5
    # mmol/L, which is the design's number and is written here in mg/dL because
    # everything on this chart is (SPEC §4.1).
    MIN_CEILING_GAP_MGDL = 1.5 * Glucose::Units::MGDL_PER_MMOL

    # The band is walked in five-minute steps, which is the sensor's own
    # cadence: a boundary can only land where a reading could.
    BAND_STEP_MIN = 5

    Point = Struct.new(:x, :y, :fill, :minute, :value_mgdl, keyword_init: true)

    # One run of the target band at one ceiling. `moved` is the ones a temp
    # target or a preset lifted or lowered, which are the ones that get an edge
    # drawn along the top (SPEC §8.3.5).
    BandSegment = Struct.new(:x, :y, :width, :height, :moved, keyword_init: true) do
      def moved? = !!moved
    end

    # The readout that sits against the now-marker on today.
    NowPill = Struct.new(:value, :qualifier, :fill, :age_leads, keyword_init: true)

    attr_reader :low, :high, :units

    # `targets:` are `Charts::AdjustmentLane::TargetRun`s — the hours the user
    # told the loop to aim somewhere else. Empty everywhere but the daily view,
    # where an empty list draws exactly the one full-width band it always drew.
    def initialize(readings, low:, high:, units:, timezone: Current.timezone, marker: nil,
                   targets: [])
      @readings = readings
      @low = low
      @high = high
      @units = units
      @timezone = timezone
      @marker = marker
      @targets = targets
    end

    def points
      @points ||= minute_values.filter_map do |minute, value|
        next nil unless value.between?(V_MIN_MGDL, V_MAX_MGDL)

        Point.new(
          x: DayGeometry.x(minute),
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

        { x: DayGeometry.x(minute), edge: value > V_MAX_MGDL ? :top : :bottom,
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
        age_leads: stale?
      )
    end

    # The white band between the bottom and top of the target range.
    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    # The same band, in runs, because its ceiling follows a temp target
    # (SPEC §8.3.5).
    #
    # An hour spent at 9 mmol/L during a walk you set an 8.0 target for is not
    # a drift towards high: it is the number you asked for. The band says so by
    # rising for exactly those hours and dropping back after, which is the one
    # thing on this chart that answers "was I in range" — leaving it flat under
    # a temp target makes it answer the wrong question.
    #
    # The floor never moves. Only the ceiling does, and only when a run
    # carrying a target is in force: the latest one to have started wins,
    # because presets are activated one on top of another.
    def band_segments
      @band_segments ||= build_band_segments
    end

    # A dashed line along the top of each moved run, so the raised ceiling
    # reads as a boundary rather than as a step in a white shape.
    def band_edges
      band_segments.select(&:moved?).map do
        { x1: it.x, x2: (it.x + it.width).round(1), y: it.y }
      end
    end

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

    def build_band_segments
      segments = []
      from = 0
      ceiling = ceiling_at(0)

      (BAND_STEP_MIN..DayGeometry::MINUTES).step(BAND_STEP_MIN) do |minute|
        if minute == DayGeometry::MINUTES
          segments << band_segment(from, minute, ceiling)
          break
        end

        found = ceiling_at(minute)
        next if found == ceiling

        segments << band_segment(from, minute, ceiling)
        from = minute
        ceiling = found
      end

      segments
    end

    def band_segment(from, to, ceiling)
      x = DayGeometry.x(from)
      BandSegment.new(x: x, y: y(ceiling), width: (DayGeometry.x(to) - x).round(1),
                      height: (y(@low) - y(ceiling)).round(1), moved: ceiling != @high)
    end

    # The target the loop was aiming at, plus half the width of the range the
    # user reads by — a target with no room around it would draw a band too
    # thin to see. Floored so that a low temp target narrows the band from the
    # top rather than inverting it.
    def ceiling_at(minute)
      run = @targets.select { minute >= it.start_min && minute < it.end_min }
                    .max_by(&:start_min)
      return @high if run.nil?

      [ @low + MIN_CEILING_GAP_MGDL, run.target_mgdl + (@high - @low) / 2.0 ].max
    end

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
