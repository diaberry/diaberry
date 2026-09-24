module Charts
  # The horizontal axis every daily chart shares: the day's first moment on
  # the left, its last on the right, a 46-unit gutter for the axis labels
  # (SPEC §8.3). A day is 1440 minutes unless the clock changed inside it —
  # 1380 or 1500 on the DST days, anything up around a flight — and the plot
  # is always the same width, so `length` is what one minute is worth.
  # Gridlines every three hours on an ordinary day; a day that is not ordinary
  # takes its own from `Zones::Day#ticks`.
  module DayGeometry
    WIDTH = 1000
    GUTTER = 46
    PLOT_WIDTH = WIDTH - GUTTER
    MINUTES = 1440
    GRID_STEP = 180

    class << self
      # Elapsed minutes to an x coordinate. A day of no length has nothing to
      # place, and everything lands on the gutter rather than dividing by 0.
      def x(minute, length = MINUTES)
        return GUTTER.to_f if length.zero?
        (GUTTER + minute.to_f / length * PLOT_WIDTH).round(1)
      end

      # And back again, for the scrub.
      def minute_at(x, length = MINUTES)
        return 0 if length.zero?
        ((x - GUTTER) / PLOT_WIDTH * length).round.clamp(0, length - 1)
      end

      def grid_lines(day = nil)
        return (0..7).map { x(it * GRID_STEP) } if day.nil? || day.ordinary?
        day.ticks.map { x(it.elapsed, day.length) }
      end

      # The same, as a percentage of the whole width, for SVG drawn in CSS
      # pixels rather than the charts' viewBox (the day's ticks, its marker).
      def percent(minute, length = MINUTES) = (x(minute, length) / WIDTH * 100).round(2)
    end
  end
end
