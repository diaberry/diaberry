module Charts
  # The horizontal axis every daily chart shares: 00:00 on the left, 24:00 on
  # the right, a 46-unit gutter for the axis labels, gridlines every three
  # hours (PLAN §8.3).
  module DayGeometry
    WIDTH = 1000
    GUTTER = 46
    PLOT_WIDTH = WIDTH - GUTTER
    MINUTES = 1440
    GRID_STEP = 180

    HOUR_LABELS = [ "12 am", "3 am", "6 am", "9 am", "12 pm", "3 pm", "6 pm", "9 pm" ].freeze

    class << self
      # Minutes since local midnight to an x coordinate.
      def x(minute) = (GUTTER + minute.to_f / MINUTES * PLOT_WIDTH).round(1)

      # And back again, for the scrub.
      def minute_at(x) = ((x - GUTTER) / PLOT_WIDTH * MINUTES).round.clamp(0, MINUTES - 1)

      def grid_lines = (0..7).map { x(it * GRID_STEP) }

      # "7:05 am", the way the prototype's clock() writes it.
      def clock(minute)
        hour = (minute / 60) % 24
        meridiem = hour < 12 ? "am" : "pm"
        display = hour % 12
        display = 12 if display.zero?
        format("%d:%02d %s", display, minute % 60, meridiem)
      end
    end
  end
end
