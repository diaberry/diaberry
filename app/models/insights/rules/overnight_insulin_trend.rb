module Insights
  module Rules
    # 17. The basal creeping up under a night that has not changed.
    #
    # A loop that is quietly giving more insulin every week for the same
    # numbers is telling you something about the profile underneath it, and it
    # is the one trend nobody can see day by day. Both sides come out of
    # `day_stats.hourly` and the treatments already loaded — no second read.
    class OvernightInsulinTrend < Base
      COVERAGE = 70.0
      PER_THIRD = 4
      TREND_PCT = 15.0
      SAME_NUMBERS_MGDL = 9.0
      NIGHT = (0...6)

      def call
        return nil if first_third.length < PER_THIRD || last_third.length < PER_THIRD
        return nil if u1.zero?
        return nil if trend.abs < TREND_PCT
        return nil unless same_numbers?

        candidate(
          rank: (30 + trend.abs / 2).round,
          dot: :note,
          window: "nights",
          title: say(:title, p: trend.abs.round,
                             more_less: say(trend.positive? ? :more : :less)),
          body: -> { counterweight_line },
          # Less insulin for the same numbers is not a question, it is an
          # answer. Only the climb is worth taking to a clinic.
          ask: trend.positive? ? say(:ask, p: trend.round) : nil
        )
      end

      # The nights the claim ends on, newest first, each with what the loop gave
      # and where the night sat.
      def evidence
        return nil if last_third.empty?
        sources(:overnight_insulin_trend, last_third.reverse.map { row_for(it) },
                counter: counterweight_line)
      end

      private

      # Only the nights we could actually see: a night the sensor was off for
      # has an average nobody should compare anything against.
      def nights
        @nights ||= context.day_stats.select { DayVector.new(it).coverage(NIGHT) >= COVERAGE }
                           .sort_by(&:day)
      end

      def third = @third ||= nights.length / 3

      def first_third = @first_third ||= nights.first(third)
      def last_third = @last_third ||= nights.last(third)

      def units_over(rows) = rows.map { context.overnight_insulin(it.day) }

      def u1 = @u1 ||= Stats.median(units_over(first_third))
      def u2 = @u2 ||= Stats.median(units_over(last_third))

      def trend = @trend ||= (u2 - u1) / u1 * 100

      def night_mean(rows)
        means = rows.filter_map { DayVector.new(it).mean(NIGHT) }
        means.empty? ? nil : Stats.mean(means)
      end

      # "For the same numbers" means the glucose did not move the way the
      # insulin did: more insulin and the nights did not fall, or less and they
      # did not rise.
      def same_numbers?
        g1, g2 = night_mean(first_third), night_mean(last_third)
        return false if g1.nil? || g2.nil?
        trend.positive? ? g2 >= g1 - SAME_NUMBERS_MGDL : g2 <= g1 + SAME_NUMBERS_MGDL
      end

      # The two medians are the whole claim, so they are the body as well as
      # the grey line (SPEC §9 rule 17).
      def counterweight_line
        counterweight(k: Words.number(first_third.length), u1: Words.units(u1),
                      k2: Words.number(last_third.length), u2: Words.units(u2))
      end

      def row_for(stat)
        source_row(stat.day,
                   note: note(:overnight_units, u: Words.units(context.overnight_insulin(stat.day))),
                   meta: meta(:night_average, v: fmt(DayVector.new(stat).mean(NIGHT)), unit: unit))
      end
    end
  end
end
