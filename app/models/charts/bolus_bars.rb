module Charts
  # The bolus chart: one bar per dose, height against the day's largest
  # (SPEC §8.3.2).
  #
  # Automated micro-boluses are drawn, but thin and pale. An AID system emits
  # dozens a day, and giving each one a full bar buries the meal doses that the
  # chart is there to show — the design leaves them out altogether, but they
  # are real insulin and belong somewhere.
  class BolusBars
    HEIGHT = 120
    TOP = 8
    BASELINE = 100
    BAR_WIDTH = 7
    AUTO_BAR_WIDTH = 3
    MIN_HEIGHT = 2
    FULL_HEIGHT = 88
    # Below this, a single small correction would fill the chart.
    MIN_SCALE_UNITS = 2.5

    MANUAL_FILL = "var(--blue-500)".freeze
    AUTO_FILL = "var(--blue-400)".freeze

    Bar = Struct.new(:x, :y, :width, :height, :minute, :units, :label, :fill, :automatic,
                     keyword_init: true) do
      def automatic? = automatic
    end

    # `day:` places the bars at elapsed minutes across the day's real length,
    # as `DayTrace` does (SPEC §8.3).
    def initialize(treatments, zones: Current.zones, day: nil)
      doses = treatments.select { it.bolus? && it.insulin.to_f.positive? }
      @manual = doses.reject(&:automatic).sort_by(&:occurred_at)
      @automated = doses.select(&:automatic).sort_by(&:occurred_at)
      @zones = Zones::Timeline.coerce(zones)
      @day = day
    end

    def any? = @manual.any? || @automated.any?

    def count = @manual.length
    def total_units = @manual.sum { it.insulin.to_f }

    def automated_count = @automated.length
    def automated_units = @automated.sum { it.insulin.to_f }
    def automated? = @automated.any?

    # Every dose, automated or not. Scaling to the manual ones alone drew an
    # SMB taller than the bar it was measured against on a day the loop did
    # most of the work.
    def scale
      largest = (@manual + @automated).map { it.insulin.to_f }.max || 0
      [ MIN_SCALE_UNITS, largest ].max
    end

    def bars
      @bars ||= (@automated.map { bar_for(it, automatic: true) } +
                 @manual.map { bar_for(it, automatic: false) })
    end

    def axis_labels
      [ { y: BASELINE - FULL_HEIGHT, label: format("%.1f", scale) },
        { y: BASELINE, label: "0" } ]
    end

    # The total, and nothing else: a count of doses is a number about the pump
    # rather than about the day, and on an AID the automated ones make it a
    # number nobody could act on.
    def note(today: false)
      return "no boluses" unless any?
      "#{format('%.1f', total_units + automated_units)} U#{" so far" if today}"
    end

    # The scrub reads every dose, automated or not.
    def samples = bars.map { [ it.minute, it.units ] }.sort_by(&:first)

    private

    def bar_for(treatment, automatic:)
      minute = minute_of(treatment)
      height = [ MIN_HEIGHT, treatment.insulin.to_f / scale * FULL_HEIGHT ].max.round(1)
      width = automatic ? AUTO_BAR_WIDTH : BAR_WIDTH
      Bar.new(
        x: (DayGeometry.x(minute, @day&.length || DayGeometry::MINUTES) - width / 2.0).round(1),
        y: (BASELINE - height).round(1),
        width: width,
        height: height,
        minute: minute,
        units: treatment.insulin.to_f,
        label: treatment.label,
        fill: automatic ? AUTO_FILL : MANUAL_FILL,
        automatic: automatic
      )
    end

    def minute_of(treatment) = @day ? @day.elapsed(treatment.occurred_at) : @zones.clock_minute(treatment.occurred_at)
  end
end
