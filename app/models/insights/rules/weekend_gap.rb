module Insights
  module Rules
    # 9. Weekends that behave unlike the rest of the week.
    #
    # The rewrite (SPEC §9): "Weekends run differently" says nothing a person
    # could act on, and the two percentages sat in the body. The title carries
    # the gap; the body says the one thing about a weekend anybody can name —
    # when the first meal happened, and when it was dosed.
    class WeekendGap < Base
      GAP = 8
      MIN_DAYS = 2
      LEVER_DAYS = 4

      def call
        return nil if weekend.length < MIN_DAYS || weekday.length < MIN_DAYS

        gap = (weekend_tir - weekday_tir).abs
        return nil if gap < GAP

        candidate(
          rank: 20 + gap.round,
          dot: :note,
          title: say(:title, g: Words.number(gap.round),
                             dir: say(weekend_tir < weekday_tir ? :lower : :higher)),
          body: -> { body },
          ask: say(:ask, x: pct(weekend_tir), y: pct(weekday_tir))
        )
      end

      # Every weekend day, newest first, each saying which of the two it was.
      def evidence
        return nil if weekend.empty?
        rows = weekend.sort_by(&:day).reverse.map { row_for(it) }
        sources(:weekend_gap, rows, counter: counterweight_line)
      end

      private

      def with_readings(stats) = stats.select(&:any_readings?)

      def weekend
        @weekend ||= with_readings(context.day_stats.select { it.day.saturday? || it.day.sunday? })
      end

      def weekday
        @weekday ||= with_readings(context.day_stats.reject { it.day.saturday? || it.day.sunday? })
      end

      def weekend_tir = @weekend_tir ||= Glucose::Aggregate.new(weekend, days: weekend.length).tir
      def weekday_tir = @weekday_tir ||= Glucose::Aggregate.new(weekday, days: weekday.length).tir

      # ---- the lever --------------------------------------------------------

      # A day's first food, meal-sized or not: on a slow Saturday it is often a
      # coffee and a pastry, and the point is when the day started, not whether
      # it cleared twenty grams.
      def first_meal_on(day)
        context.carb_entries
               .select { it[:day] == day && it[:carbs].to_f >= Thresholds::FIRST_MEAL_GRAMS }
               .min_by { it[:minute] }
      end

      def first_meals(stats) = stats.filter_map { first_meal_on(it.day) }

      def weekend_meals = @weekend_meals ||= first_meals(weekend)
      def weekday_meals = @weekday_meals ||= first_meals(weekday)

      def median_minute(meals) = Stats.median(meals.map { it[:minute] })

      # Nil when nothing on that side was dosed at all, which `Words.dosing`
      # says out loud rather than hiding behind a number.
      def median_dosing(meals)
        minutes = meals.filter_map { context.prebolus_minutes(it) }
        minutes.empty? ? nil : Stats.median(minutes)
      end

      def gate_met?
        weekend_meals.length >= LEVER_DAYS && weekday_meals.length >= LEVER_DAYS
      end

      def body
        return counterweight_line unless gate_met?

        shift = median_minute(weekend_meals) - median_minute(weekday_meals)
        words = { pw: Words.dosing(median_dosing(weekend_meals)),
                  pd: Words.dosing(median_dosing(weekday_meals)) }
        return say(:body, **words) if shift.abs < Thresholds::MEAL_SHIFT_MINUTES

        say(:body_shifted, dur: Words.duration(shift.abs),
                           later_earlier: say(shift.positive? ? :later : :earlier), **words)
      end

      def counterweight_line = counterweight(y: pct(weekday_tir))

      def row_for(stat)
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)),
                   meta: meta(stat.day.saturday? ? :saturday : :sunday))
      end
    end
  end
end
