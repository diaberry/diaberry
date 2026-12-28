module TimeMachine
  # Five steps from the person's own lowest month to their highest (SPEC
  # §8.4.8), so a colour says how a month compares with the others and nothing
  # about a target.
  class Scale
    STEPS = 5

    attr_reader :low, :high

    # Thin months are left out, unless every month is thin.
    def self.for(months, metric)
      told = months.filter_map { |month| (value = metric.value(month.tally)) && [ month, value ] }
      solid = told.reject { |month, _| metric.thin?(month.tally) }

      new((solid.presence || told).map(&:last), least: metric.least)
    end

    def initialize(values, least:)
      @low, @high = values.empty? ? [ 0.0, least.to_f ] : values.minmax.map(&:to_f)
      return unless @high - @low < least

      @low = [ (@low + @high - least) / 2.0, 0.0 ].max
      @high = @low + least
    end

    # 1 for the palest, 5 for the deepest, on the number before any rounding.
    def step(value) = ((value - low) * STEPS / (high - low)).floor.clamp(0, STEPS - 1) + 1

    # Single days swing further than months do, so theirs reach half the span
    # further at each end.
    def for_days
      half = (high - low) / 2.0
      Scale.new([ [ low - half, 0.0 ].max, high + half ], least: 0)
    end
  end
end
