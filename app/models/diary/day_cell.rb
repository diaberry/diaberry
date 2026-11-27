module Diary
  # One square of the calendar. Everything it needs comes from a `day_stats`
  # row plus that day's tags — no raw readings (SPEC §8.2).
  class DayCell
    MONTHS = Window::MONTHS
    WEEKDAYS = %w[Monday Tuesday Wednesday Thursday Friday Saturday Sunday].freeze
    RING_CIRCUMFERENCE = 94.2
    GOOD_TIR = Glucose::Aggregate::GOOD_TIR

    # `flight` is "Flew to Tokyo" on a day the plane left, and nil otherwise.
    attr_reader :date, :stat, :tags, :flight

    def initialize(date:, stat: nil, tags: [], first_in_window: false, today: nil,
                   minutes_elapsed: nil, units: Glucose::Units::MMOL, flight: nil)
      @date = date
      @flight = flight
      @stat = stat
      @tags = tags
      @first_in_window = first_in_window
      @today = today
      @minutes_elapsed = minutes_elapsed
      @units = units
    end

    def filler? = false
    def today? = @date == @today
    def data? = @stat&.any_readings?
    def tagged? = @tags.any?

    # "19 Aug" on the first cell and on the first of a month, otherwise "19".
    def date_label
      return "#{@date.day} #{MONTHS[@date.month - 1]}" if @first_in_window || @date.day == 1
      @date.day.to_s
    end

    def month_label
      return MONTHS[@date.month - 1] if @first_in_window || @date.day == 1
      nil
    end

    def day_number = @date.day.to_s

    # The hover card says "Friday 21 Aug"; the phone detail card says
    # "Friday, 21 Aug" — the two differ on purpose, so keep it.
    def weekday_title = "#{weekday} #{@date.day} #{MONTHS[@date.month - 1]}"

    def detail_title = "#{weekday}, #{@date.day} #{MONTHS[@date.month - 1]}"

    def weekday = WEEKDAYS[(@date.wday + 6) % 7]

    # What the day is missing: the part not lived yet. A finished day says
    # nothing — the hollow in its bar is the whole of what a missing sensor
    # has to say, and the day's own chart shows the hole to anyone who opens
    # it (SPEC §8.2.2).
    def partial_note
      today? ? "so far today" : nil
    end

    def tir
      return nil unless data?
      @stat.pct_target.round
    end

    def tir_label
      return "—" unless data?
      "#{tir}%"
    end

    def tir_note = today? ? "so far" : nil

    # The side an off-target day spent more time on, `:low` or `:high`; nil for
    # a day that was on target, one with no data, and today, which is not over.
    def off_side
      return nil unless data?
      return nil if today? || tir >= GOOD_TIR
      @stat.dominant_side
    end

    # An off-target day is coloured by whichever side it spent more time on.
    def tir_class
      return "day-cell__tir" unless off_side
      "day-cell__tir day-cell__tir--off tir--#{off_side}"
    end

    def ring_class
      return "ring--none" unless data?
      return "ring--partial" if today?
      return "ring--target" if tir >= GOOD_TIR
      "ring--#{@stat.dominant_side}"
    end

    def ring_dash
      share = data? ? (tir.to_f / 100).clamp(0.0, 1.0) : 0.0
      "#{(share * RING_CIRCUMFERENCE).round(1)} #{RING_CIRCUMFERENCE.round(1)}"
    end

    # Three coarse segments — low, in range, high — plus, for today, the part
    # of the day that has not happened yet, or for a finished day, the part the
    # sensor never saw. The percentages are of the readings there were, so a
    # day with a six-hour hole would otherwise draw a full bar and claim a
    # coverage it never had (SPEC §8.2.2).
    def bar_segments
      return [] unless data?
      shown = elapsed_share * (1 - gap_share)
      segments = [
        [ @stat.pct_low_total * shown, Glucose::Buckets::COARSE_LOW ],
        [ @stat.pct_target * shown, Glucose::Buckets::COARSE_TARGET ],
        [ @stat.pct_high_total * shown, Glucose::Buckets::COARSE_HIGH ]
      ].reject { |flex, _| flex <= 0 }
      segments << [ gap_share * 100, "var(--warm-200)" ] if gap?
      segments << [ (1 - elapsed_share) * 100, "transparent" ] if elapsed_share < 1
      segments
    end

    def range_rows
      [
        { label: "In range", value: percent(@stat&.pct_target), color: "var(--green-500)" },
        { label: "Low",      value: percent(@stat&.pct_low_total), color: "var(--coral-500)" },
        { label: "High",     value: percent(@stat&.pct_high_total), color: "var(--violet-400)" }
      ]
    end

    def stat_rows
      [
        { label: "Average glucose", value: Glucose::Units.format(@stat&.avg_mgdl, units: @units, with_unit: true) },
        { label: "Bolus", value: units_label(@stat&.bolus_units) },
        { label: "Basal", value: units_label(@stat&.basal_units) }
      ]
    end

    private

    # Today's hole is the part of the day still to come, which the transparent
    # remainder already says; drawing it twice would double-count it.
    def gap? = !today? && @stat.present? && @stat.gap?

    def gap_share
      return 0.0 unless gap?
      (@stat.gap_minutes.to_f / 1440).clamp(0.0, 1.0)
    end

    def elapsed_share
      return 1.0 unless today? && @minutes_elapsed
      # The nominal day is enough for a visual proportion; the clamp absorbs
      # the two DST days.
      (@minutes_elapsed.to_f / 1440).clamp(0.05, 1.0)
    end

    def percent(value) = value.nil? ? "—" : "#{value.round(1)}%"

    def units_label(value) = value.nil? ? "—" : format("%.1f U", value)
  end

  # The leading blanks that push the first day under its weekday column.
  class FillerCell
    def filler? = true
    def today? = false
    def data? = false
    def tagged? = false
    def tags = []
  end
end
