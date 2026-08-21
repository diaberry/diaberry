module Insights
  module Rules
    # 7. A low, then a high right after it — the shape of over-correcting.
    class ReboundHighs < Base
      THRESHOLD = 3
      WITHIN = 2.hours

      def call
        count = rebounds
        return nil if count < THRESHOLD

        candidate(
          rank: 35 + count * 3,
          dot: :high,
          title: "Highs often follow your lows.",
          body: "#{count} times a low turned into a high within two hours — " \
                "over-correction is the usual suspect.",
          ask: "#{count} times in the last #{period} a low was followed by a high within two " \
               "hours. How should I treat a low without overshooting?"
        )
      end

      private

      # Each low episode counts once: a run of low readings is one event, and
      # the first high after it is the rebound.
      def rebounds
        readings = context.readings
        low = context.low
        high = context.high
        count = 0
        index = 0

        while index < readings.length
          unless readings[index][:value] < low
            index += 1
            next
          end

          episode_start = readings[index][:at]
          index += 1 while index < readings.length && readings[index][:value] < low

          deadline = episode_start + WITHIN
          rebounded = false
          scan = index
          while scan < readings.length && readings[scan][:at] <= deadline
            if readings[scan][:value] > high
              rebounded = true
              break
            end
            scan += 1
          end

          count += 1 if rebounded
        end

        count
      end
    end
  end
end
