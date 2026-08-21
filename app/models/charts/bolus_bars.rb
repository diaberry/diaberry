module Charts
  # The bolus chart: one bar per dose, height against the day's largest
  # (PLAN §8.3.2).
  #
  # Automated micro-boluses are drawn, but thin and pale. An AID system emits
  # dozens a day, and giving each one a full bar buries the meal doses that the
  # chart is there to show — the prototype leaves them out altogether, but they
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

    def initialize(treatments, timezone: Current.timezone)
      doses = treatments.select { it.bolus? && it.insulin.to_f.positive? }
      @manual = doses.reject(&:automatic).sort_by(&:occurred_at)
      @automated = doses.select(&:automatic).sort_by(&:occurred_at)
      @timezone = timezone
    end

    def any? = @manual.any? || @automated.any?

    def count = @manual.length
    def total_units = @manual.sum { it.insulin.to_f }

    def automated_count = @automated.length
    def automated_units = @automated.sum { it.insulin.to_f }
    def automated? = @automated.any?

    # The scale follows the manual doses: they are what the chart is about.
    def scale = [ MIN_SCALE_UNITS, @manual.map { it.insulin.to_f }.max || 0 ].max

    def bars
      @bars ||= (@automated.map { bar_for(it, automatic: true) } +
                 @manual.map { bar_for(it, automatic: false) })
    end

    def axis_labels
      [ { y: BASELINE - FULL_HEIGHT, label: format("%.1f", scale) },
        { y: BASELINE, label: "0" } ]
    end

    def note
      return "no boluses" unless any?
      parts = []
      parts << "#{count} #{count == 1 ? 'bolus' : 'boluses'} · #{format('%.1f', total_units)} U" if count.positive?
      parts << "#{format('%.1f', automated_units)} U automated" if automated?
      parts.join(" · ")
    end

    # The scrub reads every dose, automated or not.
    def samples = bars.map { [ it.minute, it.units ] }.sort_by(&:first)

    private

    def bar_for(treatment, automatic:)
      minute = minute_of(treatment)
      height = [ MIN_HEIGHT, treatment.insulin.to_f / scale * FULL_HEIGHT ].max.round(1)
      width = automatic ? AUTO_BAR_WIDTH : BAR_WIDTH
      Bar.new(
        x: (DayGeometry.x(minute) - width / 2.0).round(1),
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

    def minute_of(treatment)
      local = treatment.occurred_at.in_time_zone(@timezone)
      local.hour * 60 + local.min
    end
  end
end
