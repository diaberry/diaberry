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
          window: Words::EXPWIN[0],
          title: "Your lows happen while you sleep.",
          body: "#{share.round}% of this period's lows were overnight.",
          ask: "#{share.round}% of my lows happen between midnight and 6 am. " \
               "What should we change about my overnight basal?"
        )
      end

      # One row per overnight episode, newest first — an episode, not a
      # reading, so a long dip is one night rather than twelve rows.
      def evidence
        overnight = context.low_episodes.select { it.part.zero? }
        rows = overnight.reverse.map { row_for(it) }
        nights = overnight.map(&:day).uniq.length
        sources(:overnight_lows, rows,
                counter: counterweight(days_with_data - nights, **low_words))
      end

      private

      def row_for(episode)
        source_row(episode.day, note: note(:low_at, t: Words.clock(episode.minute)),
                   meta: meta(:down_to, v: fmt(episode.value), unit: unit),
                   focus: episode.nadir)
      end
    end
  end
end
