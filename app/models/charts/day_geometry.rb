module Charts
  # The horizontal axis every daily chart shares: 00:00 on the left, 24:00 on
  # the right, a 46-unit gutter for the axis labels, gridlines every three
  # hours (SPEC §8.3). Their labels are `Clock.hour_labels`.
  module DayGeometry
    WIDTH = 1000
    GUTTER = 46
    PLOT_WIDTH = WIDTH - GUTTER
    MINUTES = 1440
    GRID_STEP = 180

    class << self
      # Minutes since local midnight to an x coordinate.
      def x(minute) = (GUTTER + minute.to_f / MINUTES * PLOT_WIDTH).round(1)

      # And back again, for the scrub.
      def minute_at(x) = ((x - GUTTER) / PLOT_WIDTH * MINUTES).round.clamp(0, MINUTES - 1)

      def grid_lines = (0..7).map { x(it * GRID_STEP) }
    end
  end
end
