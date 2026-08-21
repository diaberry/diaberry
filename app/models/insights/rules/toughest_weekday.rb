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

        candidate(
          rank: 40 + gap.round,
          dot: :note,
          title: "#{worst[:name]}s are your toughest day.",
          body: "#{pct(worst[:tir])}% in range, against #{pct(other_average)}% otherwise.",
          ask: "#{worst[:name]}s are my worst day (#{pct(worst[:tir])}% in range against " \
               "#{pct(other_average)}% otherwise). What could explain that?"
        )
      end
    end
  end
end
