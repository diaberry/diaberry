module Insights
  module Rules
    # 1. A part of the day that runs high.
    class TimeOfDayHighs < Base
      THRESHOLD = 20

      def call
        return nil if worst.nil? || worst[:above] < THRESHOLD

        candidate(
          rank: worst[:above],
          dot: :high,
          subject: worst[:name].delete_prefix("in the "),
          window: Words::EXPWIN[worst[:index]],
          title: "You run high #{worst[:name]}.",
          body: "#{worst[:above]}% above range, #{worst[:from]} to #{worst[:to]}.",
          ask: "My glucose runs high #{worst[:name]} (#{worst[:above]}% above range, " \
               "#{worst[:from]} to #{worst[:to]}). What should I change?"
        )
      end

      # Every day where a quarter or more of that window was above range,
      # worst first, with the peak marked and whatever was logged inside the
      # window beside it.
      def evidence
        return nil if worst.nil?
        ranked = candidate_days.sort_by { |share, row| [ -share, -row.day.jd ] }
        sources(:time_of_day_highs, ranked.map(&:last),
                counter: counterweight(days_in_window - ranked.length,
                                       plural: Words::PLURAL[worst[:index]]))
      end

      private

      def worst = @worst ||= context.day_window_stats.max_by { it[:above] }

      def hours = @hours ||= (worst[:from_hour] * 60)...(worst[:to_hour] * 60)

      def days_in_window
        context.readings_by_day.count { |_, readings| readings.any? { hours.cover?(it[:minute]) } }
      end

      def candidate_days
        context.readings_by_day.filter_map do |day, readings|
          inside = readings.select { hours.cover?(it[:minute]) }
          next if inside.empty?

          share = inside.count { it[:value] > context.high }.to_f / inside.length
          next if share < Thresholds::HIGH_WINDOW_SHARE

          peak = inside.max_by { |reading| [ reading[:value], -reading[:minute] ] }
          [ share, source_row(day, note: note(:window_above, pct: (share * 100).round),
                              meta: peak_meta(day, peak), focus: peak) ]
        end
      end

      def peak_meta(day, peak)
        grams = context.carb_entries.select { it[:day] == day && hours.cover?(it[:minute]) }
                       .sum { it[:carbs].to_f }
        key = grams.positive? ? :peak_with_carbs : :peak_alone
        meta(key, v: fmt(peak[:value]), unit: unit, t: Words.clock(peak[:minute]),
             g: Words.grams(grams))
      end
    end
  end
end
