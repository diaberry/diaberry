module Charts
  # One day's trace at 112×26, for a source row under an open pattern
  # (SPEC §8.4.2). The in-range band is drawn behind it and a dot marks the
  # moment the claim is about — the peak, or the low — so the row can be read
  # at a glance before the words are.
  #
  # The scale is the day's own: a day that never left range fills the band, a
  # day that spiked flattens against the top. That is the point. Comparing two
  # sparklines is not what they are for; checking one claim is.
  class Spark
    WIDTH = 112
    HEIGHT = 26
    VIEW_WIDTH = 100
    # The trace lives between y 2 and y 24, leaving room for the dot's radius
    # at either edge.
    TOP = 2
    SPAN = 22
    DOT_R = 2.4
    MIN_BAND = 2

    DOT_FILL = { low: "var(--coral-500)", high: "var(--violet-400)",
                 target: "var(--green-500)" }.freeze

    def initialize(readings, low:, high:, focus_minute: nil)
      @readings = Array(readings)
      @low = low
      @high = high
      @focus_minute = focus_minute
    end

    # A day with no readings draws its band and nothing else.
    def any? = @readings.any?

    def band_y = any? ? y(@high) : TOP
    def band_height = any? ? [ MIN_BAND, (y(@low) - y(@high)).round(1) ].max : SPAN

    # Every reading would be 288 points in 112 pixels. Forty is more than the
    # eye can use and a tenth of the markup.
    def path
      return "" unless any?
      step = [ 1, @readings.length / Insights::Thresholds::SPARK_POINTS ].max
      @readings.each_with_index.select { |_, i| (i % step).zero? }
               .map { |reading, i| "#{i.zero? ? 'M' : 'L'}#{x(reading[:minute])} #{y(reading[:value])}" }
               .join(" ")
    end

    # The reading nearest the focus minute, ties to the earlier one. Nil when
    # the claim is about the whole day rather than a moment in it.
    def dot
      return nil if @focus_minute.nil? || !any?
      reading = @readings.min_by { |r| [ (r[:minute] - @focus_minute).abs, r[:minute] ] }
      { x: x(reading[:minute]), y: y(reading[:value]), fill: dot_fill(reading[:value]) }
    end

    private

    # Which side of the range the moment was on, not which of the five buckets:
    # at 2.4px radius the two coral tones are one colour.
    def dot_fill(value)
      return DOT_FILL[:low] if value < @low
      return DOT_FILL[:high] if value > @high
      DOT_FILL[:target]
    end

    def x(minute) = (minute / 1440.0 * VIEW_WIDTH * 10).round / 10.0

    def y(value)
      (((TOP + SPAN) - ((value - floor) / range) * SPAN) * 10).round / 10.0
    end

    def values = @values ||= @readings.map { it[:value] }

    def floor = @floor ||= [ values.min, @low ].min - pad
    def ceiling = @ceiling ||= [ values.max, @high ].max + pad

    def range = @range ||= (ceiling - floor).to_f

    # A flat day would divide by zero; one mg/dL of padding gives it a line
    # through the middle instead.
    def pad
      @pad ||= begin
        spread = ([ values.max, @high ].max - [ values.min, @low ].min) * 0.15
        spread.zero? ? 1 : spread
      end
    end
  end
end
