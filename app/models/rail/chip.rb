class Rail
  # A delta chip: this period against the one before, with the recommendation
  # spelled out. Patterns only (PLAN §8.6).
  class Chip
    DEFINITIONS = {
      tir: { precision: 0, good_up: true, unit: "%", goal: "Aim for 70% or more." },
      average: { precision: 1, good_up: nil, unit: nil,
                 goal: "No fixed target. Your time in range matters more." },
      insulin: { precision: 1, good_up: nil, unit: " U",
                 goal: "No recommendation here. Your dose is your own." },
      automated: { precision: 0, good_up: true, unit: "%",
                   goal: "The more time in automated, the better." },
      variability: { precision: 0, good_up: false, unit: "%", goal: "Aim for 36% or less." },
      sensor: { precision: 0, good_up: true, unit: "%",
                goal: "Below 70% and these numbers get unreliable." }
    }.freeze

    attr_reader :key, :text, :tone, :tip

    def self.for(key, aggregate:, previous:, units:)
      definition = DEFINITIONS[key]
      return nil if definition.nil?

      current = value_of(key, aggregate, units)
      before = value_of(key, previous, units)
      return nil if current.nil? || before.nil?

      new(key, current: current, before: before, **definition)
    end

    def self.value_of(key, aggregate, units)
      return nil if aggregate.nil? || !aggregate.any?

      case key
      when :tir then aggregate.tir
      when :average then Glucose::Units.display(aggregate.average_mgdl, units: units)
      when :insulin then aggregate.insulin_per_day
      when :automated then aggregate.auto_pct
      when :variability then aggregate.cv
      when :sensor then aggregate.sensor_pct
      end
    end

    def initialize(key, current:, before:, precision:, good_up:, unit:, goal:)
      @key = key
      @current = current
      @before = before
      @precision = precision
      @good_up = good_up
      @unit = unit
      @goal = goal
      build
    end

    def unchanged? = @text == "±0"

    private

    # A tenth is noise on a one-decimal figure; two points is noise on a whole
    # number.
    def epsilon = @precision.positive? ? 0.15 : 2

    def build
      delta = @current - @before
      was = "#{format("%.#{@precision}f", @before)}#{@unit}"

      if delta.abs < epsilon
        @text = "±0"
        @tone = :neutral
        @tip = "About the same as the period before, when it was #{was}.#{tail}"
        return
      end

      @text = "#{delta.positive? ? '+' : '−'}#{format("%.#{@precision}f", delta.abs)}"
      @tone = tone_for(delta)
      @tip = "#{@text} against the period before, when it was #{was}.#{verdict}#{tail}"
    end

    def tone_for(delta)
      return :neutral if @good_up.nil?
      (@good_up ? delta.positive? : delta.negative?) ? :better : :worse
    end

    def verdict
      case @tone
      when :better then " Better."
      when :worse then " Worse."
      else ""
      end
    end

    def tail = @goal.present? ? " #{@goal}" : ""
  end
end
