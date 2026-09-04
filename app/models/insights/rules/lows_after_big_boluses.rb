module Insights
  module Rules
    # 8. Big doses that end low.
    class LowsAfterBigBoluses < Base
      THRESHOLD = 3
      WITHIN = 3.hours
      LARGE_MULTIPLE = 1.5

      def call
        count = lows_after_large_doses
        return nil if count < THRESHOLD

        candidate(
          rank: 35 + count * 3,
          dot: :low,
          title: "Your bigger boluses tend to end low.",
          body: "#{count} lows landed within three hours of a large bolus.",
          ask: "#{count} of my lows came within three hours of a larger bolus. " \
               "Should my ratios or my timing change?"
        )
      end

      # One row per big bolus that was followed by a low, newest first, with
      # the dot on the low. The counterweight is the big boluses that were not.
      def evidence
        pairs = large_doses.filter_map { |dose| following_low(dose)&.then { [ dose, it ] } }
        rows = pairs.reverse.map { |dose, episode| row_for(dose, episode) }
        sources(:lows_after_big_boluses, rows,
                counter: counterweight(large_doses.length - pairs.length))
      end

      private

      def row_for(dose, episode)
        source_row(episode.day,
                   note: note(:big_bolus, u: Words.units(dose[:units]),
                              t1: Words.clock(dose[:minute]), t2: Words.clock(episode.minute)),
                   meta: meta(:gap, gap: Words.gap(((episode.nadir[:at] - dose[:at]) / 60).round)),
                   focus: episode.nadir)
      end

      def following_low(dose)
        context.low_episodes.find { it.start_at > dose[:at] && it.start_at <= dose[:at] + WITHIN }
      end

      def large_doses
        @large_doses ||= begin
          doses = context.boluses
          if doses.length < 3
            []
          else
            units = doses.map { it[:units] }.sort
            median = units[units.length / 2]
            median.to_f <= 0 ? [] : doses.select { it[:units] >= median * LARGE_MULTIPLE }
          end
        end
      end

      def lows_after_large_doses
        return 0 if large_doses.empty?

        context.lows.count do |low|
          large_doses.any? { low[:at] > it[:at] && low[:at] <= it[:at] + WITHIN }
        end
      end
    end
  end
end
