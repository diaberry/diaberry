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

      private

      def lows_after_large_doses
        doses = context.boluses
        return 0 if doses.length < 3

        units = doses.map { it[:units] }.sort
        median = units[units.length / 2]
        return 0 if median.to_f <= 0

        large = doses.select { it[:units] >= median * LARGE_MULTIPLE }
        return 0 if large.empty?

        context.lows.count do |low|
          large.any? { low[:at] > it[:at] && low[:at] <= it[:at] + WITHIN }
        end
      end
    end
  end
end
