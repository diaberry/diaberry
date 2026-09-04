module Insights
  module Rules
    # 4. One weekday clearly worse than the rest.
    class ToughestWeekday < Base
      GAP = 8
      MIN_DAYS = 2

      def call
        eligible = context.weekday_stats.select { it[:days] >= MIN_DAYS }
        return nil if eligible.length < 2

        worst = eligible.min_by { it[:tir] }
        others = eligible - [ worst ]
        return nil if others.empty?

        other_average = others.sum { it[:tir] } / others.length
        gap = other_average - worst[:tir]
        return nil if gap < GAP

        @worst = worst
        @other_average = other_average

        candidate(
          rank: 40 + gap.round,
          dot: :note,
          subject: worst[:name].downcase,
          title: say(:title, weekday: worst[:name]),
          body: say(:body, x: pct(worst[:tir]), y: pct(other_average)),
          ask: say(:ask, weekday: worst[:name], x: pct(worst[:tir]), y: pct(other_average))
        )
      end

      # Every instance of that weekday, newest first: the claim is about a day
      # of the week, so the evidence is all of them, not the bad ones.
      def evidence
        return nil if @worst.nil?
        rows = instances.reverse.map { row_for(it) }
        sources(:toughest_weekday, rows, weekday: @worst[:name],
                counter: counterweight(y: pct(@other_average)))
      end

      private

      def instances
        context.day_stats.select { (it.day.wday + 6) % 7 == @worst[:index] && it.any_readings? }
      end

      def row_for(stat)
        readings = context.readings_by_day[stat.day] || []
        source_row(stat.day, note: note(:in_range, pct: pct(stat.tir)), meta: day_shape(stat, readings))
      end

      def day_shape(stat, readings)
        return meta(:lows_recorded) if readings.any? { it[:value] < context.low }
        return meta(:mostly_above) if stat.pct_high_total >= 25
        meta(:no_lows_no_highs)
      end
    end
  end
end
