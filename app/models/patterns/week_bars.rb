module Patterns
  # Your week: one bar per weekday, Monday first (SPEC §8.4.4).
  class WeekBars
    NAMES = %w[Mon Tue Wed Thu Fri Sat Sun].freeze
    # The hour-by-hour filter labels its chips this short.
    INITIALS = %w[M Tu W Th F Sa Su].freeze

    Bar = Struct.new(:label, :name, :tir, :days, :tone, keyword_init: true) do
      def any? = days.positive?
      # A bar with a tiny share still needs to be visible as a bar.
      def height = any? ? [ tir, 2 ].max : 0
    end

    def initialize(stats)
      @stats = Array(stats)
    end

    def bars
      @bars ||= (0..6).map { bar_for(it) }
    end

    def any? = bars.any?(&:any?)

    private

    def bar_for(index)
      days = @stats.select { (it.day.wday + 6) % 7 == index && it.any_readings? }
      if days.empty?
        return Bar.new(label: NAMES[index], name: Diary::DayCell::WEEKDAYS[index], tir: nil,
                       days: 0, tone: :none)
      end

      aggregate = Glucose::Aggregate.new(days, days: days.length)
      Bar.new(label: NAMES[index], name: Diary::DayCell::WEEKDAYS[index],
              tir: aggregate.tir.round, days: days.length, tone: tone_for(aggregate))
    end

    def tone_for(aggregate)
      return :target if aggregate.tir >= Glucose::Aggregate::GOOD_TIR
      aggregate.dominant_side
    end
  end
end
