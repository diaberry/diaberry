module Insights
  module Rules
    # 9. Weekends that behave unlike the rest of the week.
    class WeekendGap < Base
      GAP = 8
      MIN_DAYS = 2

      def call
        weekend = context.day_stats.select { it.day.saturday? || it.day.sunday? }.select(&:any_readings?)
        weekday = context.day_stats.reject { it.day.saturday? || it.day.sunday? }.select(&:any_readings?)
        return nil if weekend.length < MIN_DAYS || weekday.length < MIN_DAYS

        weekend_tir = Glucose::Aggregate.new(weekend, days: weekend.length).tir
        weekday_tir = Glucose::Aggregate.new(weekday, days: weekday.length).tir
        gap = (weekend_tir - weekday_tir).abs
        return nil if gap < GAP

        candidate(
          rank: 20 + gap.round,
          dot: :note,
          title: "Weekends run differently.",
          body: "#{pct(weekend_tir)}% in range on weekends, #{pct(weekday_tir)}% on weekdays.",
          ask: "My weekends look different from my weekdays (#{pct(weekend_tir)}% in range " \
               "against #{pct(weekday_tir)}%). What usually causes that?"
        )
      end
    end
  end
end
