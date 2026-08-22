module Charts
  # The basal series for one day (SPEC §5.7): start from the scheduled profile,
  # overlay temp basals, hand back run-length-encoded segments. Used by the
  # daily chart and by DayStat.recompute for `basal_units`.
  class BasalPath
    MINUTES = 1440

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

    def initialize(day, timezone: Current.timezone, profile: UNSET, temp_basals: UNSET)
      @day = day
      @timezone = timezone
      @profile = profile == UNSET ? BasalProfile.active_on(day, timezone) : profile
      @temp_basals = temp_basals == UNSET ? default_temp_basals : Array(temp_basals)
    end

    def segments
      @segments ||= encode(minute_rates)
    end

    def total_units = segments.sum(&:units)

    def max_rate = segments.map(&:rate).max || 0.0

    # ---- chart geometry (SPEC §8.3.3) -------------------------------------

    HEIGHT = 110
    TOP = 8
    BASELINE = 90
    FULL_HEIGHT = 78
    DEFAULT_SCALE = 2.6

    # 0 to 2.6 U/hr, raised if the day went above that.
    def scale = [ DEFAULT_SCALE, max_rate ].max

    def y(rate) = (BASELINE - [ rate / scale, 1.0 ].min * FULL_HEIGHT).round(1)

    # A step line: hold each rate across its own span, then jump.
    def step_path
      return "" if segments.empty?
      segments.each_with_index.map { |segment, index|
        x0 = DayGeometry.x(segment.start_min)
        x1 = DayGeometry.x(segment.end_min)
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
      covered = Array.new(MINUTES, false)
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
      rates = Array.new(MINUTES) { |m| scheduled_rate(m) }
      @temp_basals.each do |tb|
        rate = tb.rate
        next if rate.nil?
        each_covered_minute(tb) { |m| rates[m] = rate }
      end
      rates
    end

    def scheduled_rate(minute)
      return 0.0 if @profile.nil?
      @profile.rate_at(minute)
    end

    def each_covered_minute(treatment)
      start_min = minutes_from_midnight(treatment.occurred_at)
      length = (treatment.duration_min || 0).round
      return if length <= 0
      (start_min...(start_min + length)).each do |m|
        yield m if m >= 0 && m < MINUTES
      end
    end

    # Negative for a temp basal that began yesterday and runs into this day.
    def minutes_from_midnight(time)
      midnight = @day.in_time_zone(@timezone).beginning_of_day
      ((time - midnight) / 60).floor
    end

    def encode(rates)
      out = []
      start = 0
      rates.each_with_index do |rate, i|
        next if i.zero?
        next if (rate - rates[start]).abs < 1e-9
        out << Segment.new(start_min: start, len_min: i - start, rate: rates[start])
        start = i
      end
      out << Segment.new(start_min: start, len_min: MINUTES - start, rate: rates[start])
      out
    end
  end
end
