module Insights
  # Runs every rule, keeps the best three (SPEC §9).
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
      Rules::OvernightLows,
      Rules::RecoveryAfterLow,
      Rules::MealResponseBySlot,
      Rules::DosingBeforeMeal,
      Rules::OvernightInsulinTrend,
      Rules::ExerciseAfterglow,
      Rules::PresetsThatEndLow,
      Rules::SiteAgeOutcome,
      Rules::SensorFirstDay
    ].freeze

    def self.for(context, limit: LIMIT, mutes: {}) = new(context, mutes: mutes).top(limit)

    # `mutes` is `{ [rule, subject] => date }` from `PatternMute.active_keys`.
    # One query for thirteen rules, and the report passes none.
    def initialize(context, mutes: {})
      @context = context
      @mutes = mutes || {}
    end

    def candidates
      @candidates ||= from_rules.reject { muted?(it) }
    end

    # Two insights that say the same thing about lows would be one insight said
    # twice, so a group keeps only its best (SPEC §9).
    def deduplicated
      grouped, ungrouped = candidates.partition { it.group.present? }
      best_of_each = grouped.group_by(&:group).values.map { |group| group.max_by(&:rank) }
      (ungrouped + best_of_each).sort_by { -it.rank }
    end

    def top(limit = LIMIT) = deduplicated.first(limit)

    private

    def from_rules = RULES.filter_map { it.new(@context).call }

    # Dropped before deduplication, so muting the lows-on-n-days row lets the
    # overnight-lows row through rather than silencing the whole group
    # (SPEC §8.4.2).
    def muted?(candidate) = @mutes.key?([ candidate.rule, candidate.subject.to_s ])
  end
end
