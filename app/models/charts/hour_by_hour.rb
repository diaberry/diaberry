module Charts
  # The layered percentile chart on Patterns (PLAN §8.4.6): the full range
  # behind, the middle 80% over that, the middle 50% over that, and a median
  # tick on top.
  class HourByHour
    HEIGHT = 360
    TOP = 8
    BOTTOM = 344
    V_MIN_MGDL = DayTrace::V_MIN_MGDL
    V_MAX_MGDL = DayTrace::V_MAX_MGDL

    MEDIAN_THICKNESS = 3.5

    Bar = Struct.new(:index, :x, :width, :layers, :median_x, :median_width, :median_y,
                     :from_minute, :to_minute, :percentiles, keyword_init: true)

    MODES = { "usual" => "Usual range", "full" => "Full range" }.freeze
    DEFAULT_MODE = "usual".freeze

    def initialize(slots, low:, high:, units:, mode: DEFAULT_MODE)
      @slots = slots
      @low = low
      @high = high
      @units = units
      @mode = MODES.key?(mode.to_s) ? mode.to_s : DEFAULT_MODE
    end

    def mode = @mode
    def full? = @mode == "full"

    def any? = @slots.any?

    def slot_width = DayGeometry::PLOT_WIDTH.to_f / @slots.slot_count

    def bars
      @bars ||= @slots.filled.map { bar_for(it) }
    end

    def band_y = y(@high)
    def band_height = (y(@low) - y(@high)).round(1)

    def guide_lines
      [ @low, @high, Glucose::Buckets::VERY_HIGH_MGDL ].map do |value|
        { y: y(value), label: Glucose::Units.format(value, units: @units) }
      end
    end

    def y(value_mgdl)
      clamped = value_mgdl.clamp(V_MIN_MGDL, V_MAX_MGDL)
      (TOP + (V_MAX_MGDL - clamped) / (V_MAX_MGDL - V_MIN_MGDL) * (BOTTOM - TOP)).round(1)
    end

    private

    def bar_for(slot)
      width = slot_width
      x = DayGeometry.x(slot.from_minute) + width * 0.14
      inner = width * 0.72

      Bar.new(
        index: slot.index,
        x: x.round(1),
        width: inner.round(1),
        layers: layers_for(slot),
        median_x: (x - width * 0.06).round(1),
        median_width: (inner + width * 0.12).round(1),
        median_y: (y(slot.median) - MEDIAN_THICKNESS).round(1),
        from_minute: slot.from_minute,
        to_minute: slot.to_minute,
        percentiles: slot.percentiles
      )
    end

    # Full range only appears in "Full range" mode; the other two layers are
    # always there.
    def layers_for(slot)
      out = []
      # The prototype's three greens, palest outward: all readings, the middle
      # 80%, the middle 50%.
      out << layer(slot.p(100), slot.p(0), "var(--warm-200)", 0.55) if full?
      out << layer(slot.p(90), slot.p(10), "var(--green-200)", 0.7)
      out << layer(slot.p(75), slot.p(25), "var(--green-400)", 0.55)
      out
    end

    def layer(top_value, bottom_value, fill, opacity)
      top = y(top_value)
      { y: top, height: [ 1.0, (y(bottom_value) - top).round(1) ].max, fill: fill,
        opacity: opacity }
    end
  end
end
