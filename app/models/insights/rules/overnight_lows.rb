module Insights
  module Rules
    # 13. Lows that happen while asleep — the ones worth catching.
    class OvernightLows < Base
      SHARE = 60.0
      UNTIL_MINUTE = 6 * 60

      def call
        lows = context.lows
        return nil if lows.empty?

        overnight = lows.count { it[:minute] < UNTIL_MINUTE }
        share = overnight * 100.0 / lows.length
        return nil if share < SHARE

        candidate(
          rank: 45,
          dot: :low,
          group: :lows,
          title: "Your lows happen while you sleep.",
          body: "#{share.round}% of this period's lows were overnight.",
          ask: "#{share.round}% of my lows happen between midnight and 6 am. " \
               "What should we change about my overnight basal?"
        )
      end
    end
  end
end
