module Insights
  module Rules
    # 1. A part of the day that runs high.
    class TimeOfDayHighs < Base
      THRESHOLD = 20

      def call
        worst = context.day_window_stats.max_by { it[:above] }
        return nil if worst.nil? || worst[:above] < THRESHOLD

        candidate(
          rank: worst[:above],
          dot: :high,
          title: "You run high #{worst[:name]}.",
          body: "#{worst[:above]}% above range, #{worst[:from]} to #{worst[:to]}.",
          ask: "My glucose runs high #{worst[:name]} (#{worst[:above]}% above range, " \
               "#{worst[:from]} to #{worst[:to]}). What should I change?"
        )
      end
    end
  end
end
