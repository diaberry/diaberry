module Charts
  # One day as a thumbnail, for the report's weekday grid (PLAN §8.7.8). The
  # line is broken into coloured runs so a dip below range reads as coral even
  # at this size.
  class MiniProfile
    WIDTH = 150
    HEIGHT = 88
    PADDING_X = 2
    TOP = 4
    V_MIN_MGDL = DayTrace::V_MIN_MGDL
    V_MAX_MGDL = DayTrace::V_MAX_MGDL

    # Every other reading is enough at this size.
    STRIDE = 2

    COLORS = {
      in: "var(--green-600)",
      low: "var(--coral-500)",
      high: "var(--violet-400)"
    }.freeze

    Segment = Struct.new(:kind, :points, keyword_init: true) do
      def color = COLORS.fetch(kind)
      def any? = points.length > 1
    end

    attr_reader :date, :tir

    def initialize(date:, readings:, low:, high:, tir:, timezone: Current.timezone)
      @date = date
      @readings = readings
      @low = low
      @high = high
      @tir = tir
      @timezone = timezone
    end

    def any? = @readings.any?

    def segments
      @segments ||= build.select(&:any?)
    end

    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    def day_number = @date.day.to_s
    def weekday_index = (@date.wday + 6) % 7

    private

    def x(minute) = (PADDING_X + minute.to_f / 1440 * (WIDTH - PADDING_X * 2)).round(1)

    def y(value_mgdl)
      clamped = value_mgdl.clamp(V_MIN_MGDL, V_MAX_MGDL)
      (TOP + (V_MAX_MGDL - clamped) / (V_MAX_MGDL - V_MIN_MGDL) * (HEIGHT - 12)).round(1)
    end

    # Runs meet at the point where the colour changes: each run ends on the
    # transition and the next begins on it, so the line is continuous and a
    # brief excursion still gets drawn in its own colour.
    def build
      points = sampled
      return [] if points.length < 2

      out = []
      current = Segment.new(kind: points.first[:kind], points: [])

      points.each do |point|
        if current.kind != point[:kind]
          current.points << point[:coord]
          out << current
          current = Segment.new(kind: point[:kind], points: [ point[:coord] ])
        else
          current.points << point[:coord]
        end
      end

      # A colour change on the very last reading would otherwise leave a run of
      # one point, which is not a line.
      current.points.unshift(points[-2][:coord]) if current.points.length < 2
      out << current
      out
    end

    def sampled
      @readings.each_with_index.filter_map do |reading, index|
        next unless (index % STRIDE).zero?
        { coord: "#{x(reading[:minute])},#{y(reading[:value])}",
          kind: kind_for(reading[:value]) }
      end
    end

    def kind_for(value)
      case Glucose::Buckets.classify(value, low: @low, high: @high)
      when :target then :in
      when :low, :vlow then :low
      else :high
      end
    end
  end
end
