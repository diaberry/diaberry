module Charts
  # The recolouring strip behind the target-range steppers, ported from the
  # prototype's `preview()`. A fixed seeded curve, so moving the band is the
  # only thing that changes (PLAN §8.1 step 8).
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

    def self.for(low_mgdl:, high_mgdl:, readings: nil)
      new(low_mgdl: low_mgdl, high_mgdl: high_mgdl, readings: readings)
    end

    # Onboarding has no data yet, so it gets the seeded curve. Profile shows a
    # real day, which makes the recolouring mean something.
    def initialize(low_mgdl:, high_mgdl:, readings: nil)
      @low = low_mgdl / Glucose::Units::MGDL_PER_MMOL
      @high = high_mgdl / Glucose::Units::MGDL_PER_MMOL
      @readings = readings.presence
    end

    def points
      @points ||= @readings ? from_readings : build
    end

    def band_y  = y_for(@high).round(1)
    def band_height = (y_for(@low) - y_for(@high)).round(1)
    def low_top_percent  = (y_for(@low) / HEIGHT * 100).round(2)
    def high_top_percent = (y_for(@high) / HEIGHT * 100).round(2)

    private

    def y_for(mmol) = TOP + (V_MAX - mmol) / (V_MAX - V_MIN) * PLOT_HEIGHT

    # A real day, thinned to the same number of dots as the seeded curve.
    def from_readings
      stride = [ @readings.length / POINTS, 1 ].max
      chosen = @readings.each_slice(stride).map(&:first).first(POINTS)
      chosen.each_with_index.map do |value_mgdl, index|
        mmol = value_mgdl / Glucose::Units::MGDL_PER_MMOL
        Point.new(x: ((18 + index * 13.2) * 10).round / 10.0,
                  y: (y_for(mmol.clamp(2.9, 16.2)) * 10).round / 10.0,
                  bucket: bucket_for(mmol))
      end
    end

    # The curve: a breakfast rise, a dip, a dinner rise and a small evening dip.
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
