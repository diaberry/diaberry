module Insights
  module Rules
    # 2. Lows on more than one day.
    class LowDays < Base
      THRESHOLD = 2

      def call
        days = context.low_days.length
        return nil if days < THRESHOLD

        worst = context.day_window_stats.max_by { it[:below] }

        candidate(
          rank: 60 + days,
          dot: :low,
          group: :lows,
          title: "Lows on #{days} #{'day'.pluralize(days)} in the last #{period}.",
          body: "Most often #{worst[:name]}.",
          ask: "I had lows on #{days} days in the last #{period}, most often " \
               "#{worst[:name]}. What is causing them?"
        )
      end
    end
  end
end
