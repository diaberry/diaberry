module Insights
  # Runs every rule, keeps the best three (PLAN §9).
  class Engine
    LIMIT = 3

    RULES = [
      Rules::TimeOfDayHighs,
      Rules::LowDays,
      Rules::NoLows,
      Rules::ToughestWeekday,
      Rules::PeriodOverPeriod,
      Rules::DawnClimb,
      Rules::ReboundHighs,
      Rules::LowsAfterBigBoluses,
      Rules::WeekendGap,
      Rules::BestStretch,
      Rules::ChoppyDays,
      Rules::SensorGaps,
      Rules::OvernightLows
    ].freeze

    def self.for(context, limit: LIMIT) = new(context).top(limit)

    def initialize(context)
      @context = context
    end

    def candidates
      @candidates ||= RULES.filter_map { it.new(@context).call }
    end

    # Two insights that say the same thing about lows would be one insight said
    # twice, so a group keeps only its best (PLAN §9).
    def deduplicated
      grouped, ungrouped = candidates.partition { it.group.present? }
      best_of_each = grouped.group_by(&:group).values.map { |group| group.max_by(&:rank) }
      (ungrouped + best_of_each).sort_by { -it.rank }
    end

    def top(limit = LIMIT) = deduplicated.first(limit)
  end
end
