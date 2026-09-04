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
          window: Words::EXPWIN[context.low_part_tally[:part]],
          title: "Lows on #{days} #{'day'.pluralize(days)} in the last #{period}.",
          body: "Most often #{worst[:name]}.",
          ask: "I had lows on #{days} days in the last #{period}, most often " \
               "#{worst[:name]}. What is causing them?"
        )
      end

      # Every low day, newest first, each shown at its deepest point.
      def evidence
        rows = context.low_days.reverse.filter_map { row_for(it) }
        sources(:low_days, rows,
                counter: counterweight(days_with_data - context.low_days.length, **low_words))
      end

      private

      def row_for(day)
        dip = context.readings_by_day[day]&.min_by { |r| [ r[:value], r[:minute] ] }
        return nil if dip.nil?
        source_row(day, note: note(:low_at, t: Words.clock(dip[:minute])),
                   meta: meta(:down_to, v: fmt(dip[:value]), unit: unit), focus: dip)
      end
    end
  end
end
