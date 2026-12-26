module Insights
  # Runs every rule and fills three spots, each with a job (SPEC §9): one about
  # lows, one about highs, one that is useful or good news. What is left is the
  # rest, behind "See more".
  #
  # One score for everything let the same rows win every time: low days held a
  # row in nearly every period, and a breakfast that rises twice as much as
  # lunch was found and never shown.
  class Engine
    SPOTS = 3

    # A warning about the numbers every other row is built on, so it goes first
    # in the useful spot.
    WARNING = "sensor_gaps"

    # Good news with nothing to do about it, so it goes after everything else.
    # Its rank grows with every good day, and a long run would otherwise push
    # out a row somebody could use.
    LAST = "best_stretch"

    PART_OF_DAY = "time_of_day_highs"

    # Only counts, and its count takes in the highs every other row is about.
    LONG_HIGHS = "long_highs"

    RULES = [
      Rules::TimeOfDayHighs,
      Rules::LowDays,
      Rules::NoLows,
      Rules::ToughestWeekday,
      Rules::DawnClimb,
      Rules::ReboundHighs,
      Rules::LongHighs,
      Rules::LateBolusHighNights,
      Rules::LowsAfterBigBoluses,
      Rules::WeekendGap,
      Rules::BestStretch,
      Rules::SensorGaps,
      Rules::MealResponseBySlot,
      Rules::DosingBeforeMeal,
      Rules::OvernightInsulinTrend,
      Rules::ExerciseAfterglow,
      Rules::PresetsThatEndLow,
      Rules::BedtimeAndNightLows,
      Rules::SiteAgeOutcome,
      Rules::SensorFirstDay
    ].freeze

    def self.for(context, **ignores) = new(context, **ignores).shown

    # Both are lists of `[rule, subject]` from `PatternMute.standing`, and the
    # report passes neither. `settled` ignores were pressed before today: the
    # rules skip those subjects, so the next one gets its turn. `today`'s only
    # take their row away: the spot stays empty until tomorrow, because a
    # similar row springing up under the finger reads as the press not working.
    def initialize(context, settled: [], today: [])
      @context = context
      @settled = settled
      @today = today
    end

    def candidates
      @candidates ||= from_rules.reject { ignored?(it, @settled) }
    end

    # Lows, then highs, then useful: a fixed order, so a row does not move
    # because its score did.
    def shown = @shown ||= spots.reject { ignored?(it, @today) }

    def rest = @rest ||= (deduplicated - spots).reject { ignored?(it, @today) }

    # Two insights that say the same thing would be one insight said twice, so
    # a group keeps only its best (SPEC §9).
    def deduplicated
      @deduplicated ||= begin
        grouped, ungrouped = candidates.partition { it.group.present? }
        best_of_each = grouped.group_by(&:group).values.map { |group| group.max_by { [ it.explains ? 1 : 0, it.rank ] } }
        join_meal((ungrouped + best_of_each).sort_by { [ it.rule == LAST ? 1 : 0, -it.rank ] })
      end
    end

    private

    # What the spots held this morning. A lows or a highs spot with nothing to
    # say goes to the next useful row, never to a second low or a second high.
    def spots
      @spots ||= begin
        named = [ lows_spot, highs_spot ].compact
        warnings, useful = lane(:useful).partition { it.rule == WARNING }
        named + (warnings + useful).first(SPOTS - named.length)
      end
    end

    # When the lows were is on the card already. What came before most of them is
    # not, so a row that says it goes ahead of one that counts them.
    def lows_spot = lane(:lows).find(&:explains) || lane(:lows).first

    # Mornings that run high and mornings that climb are the same mornings, so
    # it is what each can say that decides between them, not their ranks. The
    # climb goes first only when it was under way before breakfast, and not in
    # front of a row that can say when the meals were bolused.
    #
    # Long highs only counts, and its rank grows with the count, so it would
    # nearly always come first: any other row goes ahead of it, one that can say
    # why before the rest. It has the spot when it is the only one.
    def highs_spot(rows = deduplicated)
      highs = rows.select { it.lane == :highs }
      others = highs.reject { it.rule == LONG_HIGHS }
      return highs.first if others.empty?

      top = others.first
      top = others.find(&:explains) || top if highs.first.rule == LONG_HIGHS
      others.select { it.window == top.window }
            .min_by { [ it.explains ? 0 : 1, it.rule == PART_OF_DAY ? 0 : 1 ] }
    end

    # Mornings that run high and a breakfast that rises more than dinner are one
    # story, so the meal goes under the row about its own part of the day and
    # leaves the useful spot to something else. Only under the row in the highs
    # spot: behind "See more" it would be harder to find than on its own. A meal
    # the person ignored does not come back this way.
    def join_meal(rows)
      highs = highs_spot(rows)
      return rows unless highs&.rule == PART_OF_DAY
      meal = rows.find { it.joins == highs.window && !ignored?(it, @today) }
      return rows if meal.nil?

      (rows - [ meal ]).map { it.equal?(highs) ? highs.joined_by(meal) : it }
    end

    def lane(name) = deduplicated.select { it.lane == name }

    def from_rules
      RULES.filter_map do |rule|
        skip = @settled.filter_map { |key, subject| subject if key == rule.key }
        rule.new(@context, skip: skip).call unless skip.include?("")
      end
    end

    # An ignore with no subject covers the whole rule: that is what every one
    # written before a rule had subjects says.
    def ignored?(candidate, ignores)
      ignores.include?([ candidate.rule, candidate.subject.to_s ]) || ignores.include?([ candidate.rule, "" ])
    end
  end
end
