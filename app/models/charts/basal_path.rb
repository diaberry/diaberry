module Charts
  # The basal series for one day (SPEC §5.7): start from the scheduled profile,
  # overlay temp basals, hand back run-length-encoded segments. Used by the
  # daily chart and by DayStat.recompute for `basal_units`.
  class BasalPath
    # The nominal day, and the day the chart draws (00:00–24:00). The math
    # runs over the day's REAL minute count — 1380 or 1500 on the DST switch
    # days, anything from 0 up around a flight (SPEC §4.4) — so basal_units
    # and time-in-automated stay honest there; only the drawing clamps to
    # this.
    NOMINAL_MINUTES = 1440

    Segment = Struct.new(:start_min, :len_min, :rate, keyword_init: true) do
      def end_min = start_min + len_min
      def units = rate * len_min / 60.0
    end

    # `profile` and `temp_basals` default to whatever the database holds;
    # passing nil explicitly means "none", which is not the same thing.
    UNSET = Object.new.freeze

    def self.segments_for(day, **options)
      new(day, **options).segments
    end

    # `real_length:` draws across the day's real length, as the day view does
    # (SPEC §8.3); the report's pages keep the nominal 24 hours.
    def initialize(day, zones: Current.zones, profile: UNSET, temp_basals: UNSET, real_length: false)
      @day = day
      @zones = Zones::Timeline.coerce(zones)
      @day_minutes = @zones.minutes(day)
      @axis = real_length ? @day_minutes : NOMINAL_MINUTES
      @profile = profile == UNSET ? BasalProfile.active_on(day, @zones) : profile
      @temp_basals = temp_basals == UNSET ? default_temp_basals : Array(temp_basals)
    end

    def segments
      @segments ||= encode(minute_rates)
    end

    def total_units = segments.sum(&:units)

    # The rate running at the cut, for the pill against the marker. Nil on a day
    # that is over, and nil when nothing is scheduled at this minute.
    def rate_now(marker)
      cut = marker&.cut_minute
      return nil if cut.nil?

      segments.find { it.start_min <= cut && cut < it.end_min }&.rate
    end

    def max_rate = segments.map(&:rate).max || 0.0

    # ---- chart geometry (SPEC §8.3.3) -------------------------------------

    HEIGHT = 110
    TOP = 8
    BASELINE = 90
    FULL_HEIGHT = 78
    # The axis follows the day rather than a fixed 2.6 U/hr: on someone whose
    # basal never passes 0.4 a fixed ceiling drew a flat line along the floor,
    # and the shape of the day - which is what the chart is for - was invisible.
    # Half-unit steps so the number at the top is one a person would say.
    SCALE_STEP = 0.5

    def ceiling = [ (max_rate / SCALE_STEP).ceil * SCALE_STEP, SCALE_STEP ].max

    def scale = ceiling

    def y(rate) = (BASELINE - [ rate / scale, 1.0 ].min * FULL_HEIGHT).round(1)

    # A step line: hold each rate across its own span, then jump. On a report
    # page the axis is the nominal 00:00–24:00, so a fall-back day's extra
    # hour draws compressed against the right edge rather than past it.
    def step_path
      return "" if segments.empty?
      segments.each_with_index.map { |segment, index|
        x0 = DayGeometry.x([ segment.start_min, @axis ].min, @axis)
        x1 = DayGeometry.x([ segment.end_min, @axis ].min, @axis)
        level = y(segment.rate)
        "#{index.zero? ? 'M' : 'L'} #{x0} #{level} L #{x1} #{level}"
      }.join(" ")
    end

    # The same line, closed down to the baseline, for the tint underneath.
    def area_path
      return "" if segments.empty?
      "#{step_path} L #{DayGeometry::WIDTH} #{BASELINE} L #{DayGeometry.x(0)} #{BASELINE} Z"
    end

    # Labels sit at the height they actually describe, not at the plot edge.
    def axis_labels
      [ { y: y(scale), label: format("%.1f", scale) }, { y: BASELINE, label: "0" } ]
    end

    def note = "#{format('%.1f', total_units)} U delivered"

    def samples = segments.map { [ it.start_min, it.len_min, it.rate ] }

    # Minutes of the day covered by an automated temp basal — the honest half
    # of "time in automated" (SPEC §4.7).
    def automated_minutes
      covered = Array.new(@day_minutes, false)
      @temp_basals.select(&:automatic).each do |tb|
        each_covered_minute(tb) { |m| covered[m] = true }
      end
      covered.count(true)
    end

    def any_automated? = @temp_basals.any?(&:automatic)

    private

    def default_temp_basals
      Treatment.temp_basals.where(day: [ @day - 1, @day ]).chronological.to_a
    end

    def minute_rates
      rates = Array.new(@day_minutes) { |m| scheduled_rate(m) }
      @temp_basals.each do |tb|
        rate = tb.rate
        next if rate.nil?
        each_covered_minute(tb) { |m| rates[m] = rate }
      end
      rates
    end

    def scheduled_rate(minute)
      return 0.0 if @profile.nil?
      @profile.rate_at(wall_minute(minute))
    end

    # The schedule speaks clock minutes; this array is elapsed ones (SPEC
    # §4.4). On an ordinary day they agree; on a day the clock changed they
    # drift apart at the change, and only those days pay for the lookups.
    def wall_minute(minute)
      return minute if steady?
      @zones.clock_minute(midnight + minute * 60)
    end

    def steady? = @steady.nil? ? (@steady = @day_minutes == NOMINAL_MINUTES && @zones.steady?(@day)) : @steady

    def each_covered_minute(treatment)
      start_min = minutes_from_midnight(treatment.occurred_at)
      length = (treatment.duration_min || 0).round
      return if length <= 0
      (start_min...(start_min + length)).each do |m|
        yield m if m >= 0 && m < @day_minutes
      end
    end

    def midnight = @midnight ||= @zones.bounds(@day).first

    # Negative for a temp basal that began yesterday and runs into this day.
    def minutes_from_midnight(time)
      ((time - midnight) / 60).floor
    end

    # A date the clock jumped over has no minutes and no segments (SPEC §4.4).
    def encode(rates)
      return [] if rates.empty?

      out = []
      start = 0
      rates.each_with_index do |rate, i|
        next if i.zero?
        next if (rate - rates[start]).abs < 1e-9
        out << Segment.new(start_min: start, len_min: i - start, rate: rates[start])
        start = i
      end
      out << Segment.new(start_min: start, len_min: rates.length - start, rate: rates[start])
      out
    end
  end
end
