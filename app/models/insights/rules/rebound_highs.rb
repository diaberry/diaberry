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

      # Every low that turned into a high, newest first, with the dot on the
      # high rather than the low: the high is the part the claim is about.
      def evidence
        rebounded = context.low_episodes.select(&:rebounded)
        rows = rebounded.reverse.map { row_for(it) }
        sources(:rebound_highs, rows,
                counter: counterweight(context.low_episodes.length - rebounded.length))
      end

      private

      def row_for(episode)
        source_row(episode.day,
                   note: note(:rebound, t1: Words.clock(episode.minute),
                              v2: fmt(episode.rebound_value), unit: unit,
                              t2: Words.clock(minute_of(episode.rebound_at))),
                   meta: meta(:gap, gap: Words.gap(gap_minutes(episode))),
                   focus: { minute: minute_of(episode.rebound_at), value: episode.rebound_value })
      end

      def gap_minutes(episode) = ((episode.rebound_at - episode.nadir[:at]) / 60).round

      def minute_of(at)
        local = at.in_time_zone(context.timezone)
        local.hour * 60 + local.min
      end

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
