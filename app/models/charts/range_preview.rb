module Charts
  # The recolouring strip behind the target-range steppers. A fixed seeded
  # curve, so moving the band is the only thing that changes (SPEC §8.1 step 8).
  #
  # It used to draw a real day on the profile, and that was worth less than it
  # cost. What it showed was *one* day, sampled down to forty dots, picked by a
  # rule nobody on screen could see — a good day flattered the range and a
  # rough one condemned it, and either read as a summary of control rather than
  # the picture of a threshold it actually is. The seeded curve fills the box
  # and recolours under the steppers exactly as well, it matches what the
  # wizard drew while the range was being chosen, and it cannot depend on how
  # much data the reader happens to have (2026-09-12).
  class RangePreview
    WIDTH = 560
    HEIGHT = 150
    TOP = 6
    PLOT_HEIGHT = 138
    V_MAX = 18.0
    V_MIN = 2.6
    POINTS = 40
    SEED = 4242

    Point = Struct.new(:x, :y, :bucket, keyword_init: true)

    def self.for(low_mgdl:, high_mgdl:)
      new(low_mgdl: low_mgdl, high_mgdl: high_mgdl)
    end

    def initialize(low_mgdl:, high_mgdl:)
      @low = low_mgdl / Glucose::Units::MGDL_PER_MMOL
      @high = high_mgdl / Glucose::Units::MGDL_PER_MMOL
    end

    def points = @points ||= build

    def band_y  = y_for(@high).round(1)
    def band_height = (y_for(@low) - y_for(@high)).round(1)
    def low_top_percent  = (y_for(@low) / HEIGHT * 100).round(2)
    def high_top_percent = (y_for(@high) / HEIGHT * 100).round(2)

    private

    def y_for(mmol) = TOP + (V_MAX - mmol) / (V_MAX - V_MIN) * PLOT_HEIGHT

    # The curve: a breakfast rise, a dip, a dinner rise and a small evening dip.
    # POINTS dots at a fixed spacing, which together are the full width of the
    # strip — the two numbers belong to each other, and one moving without the
    # other is what left six dots huddled at the left edge.
    def build
      rng = Diaberry::SeededRandom.new(SEED)
      value = 5.2
      POINTS.times.map do |i|
        target = 6.0 +
                 5.6 * Math.exp(-(((i - 11) / 3.2)**2)) -
                 2.4 * Math.exp(-(((i - 20) / 2.6)**2)) +
                 4.4 * Math.exp(-(((i - 30) / 3.4)**2)) -
                 1.6 * Math.exp(-(((i - 37) / 2.4)**2))
        value += (target - value) * 0.55 + (rng.next_float - 0.5) * 0.55
        value = value.clamp(2.9, 16.2)
        Point.new(x: ((18 + i * 13.2) * 10).round / 10.0,
                  y: (y_for(value) * 10).round / 10.0,
                  bucket: bucket_for(value))
      end
    end

    def bucket_for(mmol)
      return :low if mmol < @low
      return :high if mmol > @high
      :target
    end
  end
end
